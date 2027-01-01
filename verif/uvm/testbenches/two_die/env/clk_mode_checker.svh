// Checks the forwarded clock against the clock mode of the run. A running clock
// must not stop from the calibration of the clock receiver to the end of
// ACTIVE. A gated clock parks in ACTIVE after the postamble, alternately high
// and low, for whole groups of 8 UI. In training an idle clock is low, except
// in the gaps between the bursts of a test, where it may alternate as well.
class clk_mode_checker extends uvm_subscriber #(clk_gap_item);
  // Maximum low time of the clock ahead of a burst that follows a high park
  localparam int MAX_LEAD_IN_UI = 8;

  // Maximum time for a word to leave the receiver after its last Valid
  localparam realtime WORD_THROUGH = 200ns;

  // Receiver treats a clock that is idle for this long as stopped
  localparam realtime LONG_REST = 120ns;

  // In a longer gap the UI isn't known accurately enough to count them
  localparam int MAX_COUNTED_UI = 512;

  // After this answer a running clock runs until the training restarts
  localparam string CLOCK_RUNS = "MBTRAIN.RXCLKCAL start resp";
  localparam string CLOCK_MAY_STOP [] = '{
    "SBINIT", "MBINIT", "MBTRAIN.SPEEDIDLE", "MBTRAIN.LINKSPEED error",
    "MBTRAIN.LINKSPEED exit", "PHYRETRAIN", "TRAINERROR",
    "LinkMgmt.RDI.Req.LinkReset", "LinkMgmt.RDI.Req.Disable"};

  // These messages end every recalibration
  localparam string LINK_ENDS [] = '{
    "SBINIT", "PHYRETRAIN", "TRAINERROR", "LinkMgmt.RDI.Rsp.LinkReset",
    "LinkMgmt.RDI.Rsp.Disable"};

  // Messages of the states that hold an idle clock low. The last one is sent in
  // LINKINIT. In the three states below the transmitters are off instead.
  localparam string TRAINING [] = '{
    "MBINIT", "MBTRAIN", "PHYRETRAIN", "LinkMgmt.RDI.Req.Active"};
  localparam string CLOCK_OFF [] = '{
    "MBINIT.PARAM", "MBINIT.CAL", "MBTRAIN.TXSELFCAL"};

  // In these states N is off or changes its phase, so only P has a defined
  // level
  localparam string P_ALONE [] = '{"MBINIT.REPAIRCLK", "MBTRAIN.SPEEDIDLE"};

  uvm_analysis_imp_packet_out #(sb_packet, clk_mode_checker) packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, clk_mode_checker)  packet_in_export;

  ucie_env_cfg cfg;

  // Log of the die that sends this clock
  train_log    log;
  int unsigned gaps;

  // Gaps longer than LONG_REST
  int unsigned long_rests;

  // Number of stops of a running clock, and of those explained by a phase write
  // of software, which are an open question
  int unsigned stops;
  int unsigned moves;

  phase_write_log     phase_writes;
  virtual link_if     link_vif;
  virtual rx_queue_if remote_rx_queue_vif;

  local bit              active;
  local longint unsigned groups_before;
  local longint unsigned words_before;

  // Adapters may send a word themselves as soon as the link is up
  local bit              word_on_way;

  local bit          must_run;
  local int unsigned rests;

  // Number of parks with one clock phase and with two
  local int unsigned phases [2];
  local realtime     new_rate_at;
  local realtime     longest_move;

  // Allowed length at the rate of the longest park
  local realtime     longest_limit;

  local int unsigned parks [2];
  local int unsigned counted;
  local int          shortest_postamble;
  local int          longest_postamble;
  local real         least_lead;
  local real         most_lead;

  // After this many edges the clock has risen at least once
  localparam int EDGES_TO_TELL = 4;
  local bit      have_last;

  // Previous gap, judged or not
  local clk_gap_item prior;

  // Remote's recalibration is running, or was running since the last gap
  local bit          recalibrates;
  local bit          ran_for_track;
  local clk_gap_item last;

  `uvm_component_utils(clk_mode_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  function void write_packet_out(sb_packet packet);
    if (packet.is_message() && packet.msg_name() == CLOCK_RUNS)
      must_run = keeps_running();
    else follow_stop(packet);

    // Answer ends before the clock stops, so the gap that ends the pattern
    // still counts as part of the recalibration
    if (packet.is_message() && packet.msg_name() == recal_checker::DONE_RESP)
    begin
      recalibrates       = 0;
      ran_for_track      = 1;
      link_vif.idle_from = link_vif.idle_edges;
      set_limit();
    end
    if (packet.is_message()) check_phases(packet.msg_name());
    check_rest(packet);
  endfunction

  local function rate_e port_rate();
    virtual phy_port_if phy_port_vif = cfg.phy_port[log.die_index].phy_port_vif;
    return rate_e'(phy_port_vif.rate);
  endfunction

  // The two phases at a quarter of the rate are used only at 24 and 32 GT/s,
  // and only if the receiver requested them
  local function bit two_phases();
    return cfg.asks_quadrature &&
           rate_gts(port_rate()) inside {24, 32};
  endfunction

  local function void check_phases(string name);

    // No UI has been measured yet at a new rate
    if (link_vif.last_ui == 0 || link_vif.t_clk < new_rate_at ||
        link_vif.burst_edges < EDGES_TO_TELL) return;
    phases[link_vif.quarter]++;
    if (link_vif.quarter != two_phases())
      `uvm_error("clk_phases", $sformatf(
        "expected the clock at %s of the rate, actual %s at %s",
        two_phases() ? "a quarter" : "half",
        link_vif.quarter ? "a quarter" : "half", name))
  endfunction

  local static function bit is_one_of(string name, string heads []);
    foreach (heads[i]) if (train_log::starts_with(name, heads[i])) return 1;
    return 0;
  endfunction

  // Level is judged at each message. The stops of a running clock are
  // checked separately. If a die answers its remote while its own test still
  // runs, the wire has the clock of the testbench, which may be in a gap.
  local function void check_rest(sb_packet packet);
    string name = packet.msg_name();
    bit    wrong;
    if (!packet.is_message() || must_run || !is_one_of(name, TRAINING) ||
        is_one_of(name, CLOCK_OFF) ||
        link_vif.patterns_asked != link_vif.patterns_sent ||
        $realtime - link_vif.t_clk < LINK_REST) return;
    rests++;

    // Two phases both park low, while a pair with one phase is complementary
    wrong = link_vif.rx_clk_p === 1'b1 ||
            (!is_one_of(name, P_ALONE) && link_vif.rx_clk_p === 1'b0 &&
             link_vif.rx_clk_n === two_phases());
    if (wrong)
      `uvm_error("clk_rest_level", $sformatf(
        "expected the clock idle low in training, got P %b and N %b at %s",
        link_vif.rx_clk_p, link_vif.rx_clk_n, name))
  endfunction

  function void write_packet_in(sb_packet packet);
    follow_stop(packet);
    if (packet.is_message() && packet.msg_name() == recal_checker::INIT_REQ)
    begin
      recalibrates  = 1;
      ran_for_track = 1;
      set_limit();
    end
  endfunction

  local function void follow_stop(sb_packet packet);
    if (!packet.is_message()) return;
    if (is_one_of(packet.msg_name(), CLOCK_MAY_STOP)) must_run = 0;

    // Recalibration that was cut short by the end of the link has no last
    // answer
    if (is_one_of(packet.msg_name(), LINK_ENDS)) recalibrates = 0;
  endfunction

  // Remote that recalibrates needs the clock without Valid
  local function void set_limit();
    link_vif.ran_on     = 0;
    link_vif.idle_limit = active && !recalibrates && !keeps_running() ?
                       2 * GROUP_UI + postamble_ui() : 0;
  endfunction

  // Called while the link is idle, after it has come up and before it goes down
  function void watch(bit enable);
    if (active && !enable) check_last_burst();
    active = enable;
    if (!enable) recalibrates = 0;
    ran_for_track = 0;
    set_limit();
    have_last     = 0;
    groups_before = link_vif.valid_groups;
    words_before  = remote_rx_queue_vif.offered;
    word_on_way   = enable && $realtime - link_vif.t_last_valid < WORD_THROUGH;
  endfunction

  // No edge has ended the last park yet. It is checked as it is, as it would
  // never be reported if the run stopped after a bad burst.
  local function void check_last_burst();
    clk_gap_item t = clk_gap_item::type_id::create("t");
    if (keeps_running() || !link_vif.open_gap(t.gap)) return;
    gaps++;
    parks[t.gap.level_p]++;
    check_all_arrived();
    check_postamble(t);
    check_start(t);
    check_level(t);
  endfunction

  // Clock block stops the clock briefly for each phase write. The spec has
  // no exception for this, so these stops are counted and reported.
  local function void check_never_parked(clk_gap_item t);
    if (!active && !must_run) return;
    stops++;
    if (phase_writes.explains(t.gap.start)) begin
      realtime limit = phase_writes.longest_stop();
      moves++;
      if (t.gap.length > longest_move) begin
        longest_move  = t.gap.length;
        longest_limit = limit;
      end
      if (t.gap.length > limit)
        `uvm_error("clk_move_long", $sformatf(
          "expected the clock back %0.2f ns after a move, it took %0.2f ns",
          limit / 1ns, t.gap.length / 1ns))
    end else
      `uvm_error("clk_parked", $sformatf(
        "expected the clock to keep running, it stopped for %0d UI in %s, %s",
        length_ui(t), log.state().name(),
        phase_writes.last_write(t.gap.start)))
  endfunction

  function void write(clk_gap_item t);
    judge(t);
    prior = t;
  endfunction

  local function void judge(clk_gap_item t);
    if (t.is_runt()) begin
      `uvm_error("clk_runt", $sformatf(
        "expected %0.1f ps between clock edges, actual %0.1f ps in %s",
        t.gap.last_ui / 1ps, t.gap.length / 1ps, log.state().name()))
      return;
    end
    if (keeps_running()) begin
      check_never_parked(t);
      return;
    end
    if (!active) return;
    if (is_lead_in(t)) check_lead_in(t);
    else begin
      gaps++;
      if (t.gap.length > LONG_REST) long_rests++;
      parks[t.gap.level_p]++;
      check_all_arrived();
      check_postamble(t);
      check_start(t);
      check_level(t);
      if (t.gap.level_p === 1'b0) check_length(t);
      last      = t;
      have_last = 1;
    end
  endfunction

  // Gap is reported at the edge that ends it, so no later clock has pushed
  // out the last word of the burst yet
  local function void check_all_arrived();

    // Word takes longer on the wires if fewer Lanes carry it
    int unsigned     lanes          = $countones(log.tx_lanes());
    longint unsigned groups         = link_vif.valid_groups - groups_before;
    longint unsigned sent           = groups * lanes / (GROUPS_PER_WORD * UCIE_LANES);
    longint unsigned words_received = remote_rx_queue_vif.offered - words_before;

    // Word was already on the wires when the count began
    if (word_on_way && words_received == sent + 1) begin
      words_before++;
      words_received--;
    end
    word_on_way = 0;
    if (words_received != sent)
      `uvm_error("clk_word_left", $sformatf(
        "expected all %0d words handed over before the next burst, actual %0d",
        sent, words_received))
  endfunction

  // Clock parked high goes low just before the next burst, which appears as a
  // second gap directly after the first. The checker can be enabled between the
  // two, so the first gap counts even if it wasn't judged.
  local function bit is_lead_in(clk_gap_item t);
    realtime apart;
    if (prior == null || prior.gap.level_p !== 1'b1) return 0;

    // Sum of two real times isn't always exact in the last digit
    apart = t.gap.start - (prior.gap.start + prior.gap.length);
    return apart < t.gap.last_ui / 2 && apart > -t.gap.last_ui / 2;
  endfunction

  local function void check_lead_in(clk_gap_item t);
    if (length_ui(t) > MAX_LEAD_IN_UI)
      `uvm_error("clk_lead_in", $sformatf(
        "expected the clock low for %0d UI at most before a burst, actual %0d",
        MAX_LEAD_IN_UI, length_ui(t)))
    if (have_last && prior == last) check_high_length(t);
  endfunction

  // Low phase before the burst belongs to the gap. A high park also holds
  // back the edges that would have taken the clock low, one for a pair and one
  // for each of two phases.
  local function void check_high_length(clk_gap_item lead_in);
    int held   = link_vif.quarter ? 2 : 1;
    int length = int'((last.gap.length + lead_in.gap.length) / 1ps /
                      ucie_env_cfg::exact_ui_ps(last.gap.last_ui)) - 1 - held;
    if (length > MAX_COUNTED_UI) return;
    counted++;
    if (length % GROUP_UI != 0)
      `uvm_error("clk_high_length", $sformatf(
        {"expected the clock gated for a multiple of %0d UI around a high ",
         "park, actual %0d"}, GROUP_UI, length))
  endfunction

  // Every UI of a burst and its postamble has a clock edge, except for the last
  // one ahead of a high park
  local function int postamble_ui();
    int need = cfg.postamble_words[log.die_index] * UI_PER_WORD;
    return need < link_vif.least_postamble_ui() ? link_vif.least_postamble_ui() :
                                               need;
  endfunction

  // Clock that never stops has no gap to judge
  task run_phase(uvm_phase phase);
    virtual phy_port_if phy_port_vif = cfg.phy_port[log.die_index].phy_port_vif;
    fork
      forever begin
        link_vif.over_16g = rate_gts(port_rate()) > 16;
        @(phy_port_vif.rate);
        new_rate_at = $realtime;
      end
    join_none
    forever begin
      wait (link_vif.ran_on);
      `uvm_error("clk_not_parked", $sformatf(
        "expected the clock to stop %0d UI after the last Valid, it continues",
        postamble_ui()))
      wait (!link_vif.ran_on);
    end
  endtask

  // Software can place the clock so early that the first edge of a burst is
  // ahead of the data. The controller counts that edge, so the clock ends one
  // UI early relative to the data. The minimum of the spec still has to follow
  // the data.
  local function void check_postamble(clk_gap_item t);
    int need  = postamble_ui();
    int least = link_vif.least_postamble_ui();
    int ahead = t.gap.burst_groups > 0 && t.lead_ui() > 0 && t.lead_ui() < 1;

    // Two phases that park high each hold back their last edge
    int held           = t.gap.level_p !== 1'b1 ? 0 : link_vif.quarter ? 2 : 1;
    int words_received = t.gap.idle_edges - GROUP_UI + held;
    if (gaps == 1 || words_received < shortest_postamble) shortest_postamble = words_received;
    if (gaps == 1 || words_received > longest_postamble) longest_postamble = words_received;
    if (ran_for_track) ran_for_track = recalibrates;
    else if (words_received + ahead > need && t.gap.burst_groups > 0)
      `uvm_error("clk_postamble_long", $sformatf(
        "expected %0d UI of clock after the last group, actual %0d",
        need - ahead, words_received))
    if (words_received < least || words_received + ahead < need)
      `uvm_error("clk_postamble", $sformatf(
        "expected %0d UI of clock after the last group, actual %0d",
        need - ahead < least ? least : need - ahead, words_received))
  endfunction

  // Clock that starts after the data has no edge for the first UI. If it
  // starts earlier it only samples idle UI first.
  local function void check_start(clk_gap_item t);
    real lead = t.lead_ui();

    // Clock can also run only for Track
    if (t.gap.burst_groups == 0) return;
    if (gaps == 1 || lead < least_lead) least_lead = lead;
    if (gaps == 1 || lead > most_lead) most_lead = lead;
    if (lead < -1.0)
      `uvm_error("clk_trails", $sformatf(
        "expected an edge in the burst's first UI, got the first %0.1f UI in",
        -lead))
  endfunction

  local function void check_level(clk_gap_item t);
    if (t.gap.level_n !== (link_vif.quarter ? t.gap.level_p : ~t.gap.level_p))
      `uvm_error("clk_park_pair", $sformatf(
        "expected the pair parked at %s levels, got P %b and N %b",
        link_vif.quarter ? "equal" : "opposite", t.gap.level_p, t.gap.level_n))
    if (have_last && t.gap.level_p === last.gap.level_p)
      `uvm_error("clk_park_turn", $sformatf(
        "expected the clock to park at %b after parking at %b, actual %b",
        ~last.gap.level_p, last.gap.level_p, t.gap.level_p))
  endfunction

  local function int length_ui(clk_gap_item t);
    return t.length_ui(ucie_env_cfg::exact_ui_ps(t.gap.last_ui));
  endfunction

  // Two edges without a gap are one UI apart, which isn't part of the gap
  local function void check_length(clk_gap_item t);
    int length = length_ui(t) - 1;
    if (length > MAX_COUNTED_UI) return;
    counted++;
    if (length % GROUP_UI != 0)
      `uvm_error("clk_park_length", $sformatf(
        "expected the clock gated for a multiple of %0d UI, actual %0d",
        GROUP_UI, length))
  endfunction

  local function bit keeps_running();
    return cfg.clock_of(log.die_index) == ClkModeRunning;
  endfunction

  local function void report_steady();
    virtual clock_if clock_vif = cfg.clock_vif[log.die_index];
    if (!clock_vif.steady) return;
    `uvm_info("steady_clock_phases", $sformatf(
      "the clock block took %0d new phases without a stop",
      clock_vif.steady_moves), UVM_LOW)
    if (clock_vif.steady_moves == 0)
      `uvm_error("steady_clock_case",
        "expected new phases without a stop, software wrote none")
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("clock_mode_seen", $sformatf(
      "the clock was idle for %0d messages in training", rests), UVM_LOW)
    `uvm_info("clock_mode_seen", $sformatf(
      "%0d looks at a clock at half the rate, %0d at one at a quarter of it",
      phases[0], phases[1]), UVM_LOW)

    // Run can train with a running clock and gate it later
    if (keeps_running() || stops > 0)
      `uvm_info("clock_mode_seen", $sformatf(
        {"a running clock stopped %0d times, %0d of them for one phase write ",
         "each, for %0.2f ns at most of %0.2f ns allowed, %0.2f ns after the ",
         "write at most of %0.2f ns"}, stops, moves, longest_move / 1ns,
        longest_limit / 1ns, phase_writes.slowest / 1ns,
        phase_writes.latest_stop() / 1ns), UVM_LOW)
    report_steady();
    if (keeps_running()) return;
    `uvm_info("clock_mode_seen", $sformatf(
      {"%0d parked stretches in ACTIVE, %0d high and %0d low, lengths of %0d ",
       "checked, postamble %0d to %0d UI, clock starts %0.1f to %0.1f UI ",
       "before Valid"}, gaps, parks[1], parks[0], counted,
      shortest_postamble, longest_postamble, least_lead, most_lead), UVM_LOW)
    `uvm_info("clock_mode_seen", $sformatf(
      "%0d of them longer than %0.0f ns", long_rests, LONG_REST / 1ns),
      UVM_LOW)
  endfunction

  // Text for the result of the run, empty if the clock never stopped for
  // software
  function string stop_text();
    if (moves == 0) return "";
    return $sformatf(", %s %0d times, %0.2f of %0.2f ns at most", get_name(),
                     moves, longest_move / 1ns, longest_limit / 1ns);
  endfunction
endclass
