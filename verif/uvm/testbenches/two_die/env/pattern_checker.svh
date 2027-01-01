// Checks that the pattern on the wires has the bits, bursts, gaps and length
// that the request for the test specified, whichever die sends it
class pattern_checker extends uvm_component;
  localparam string CLEAR = "LFSR_clear_error req";

  // Sender's first message after its pattern, for each kind of test
  localparam string ENDS [] = '{
    "Tx Init D to C results req",
    "Rx Init D to C Tx Count Done req",
    "Rx Init D to C results req"};

  // End of a test is sent by the die that started it, which is either the
  // sender or its remote. Both dies can run a test at the same time.
  localparam string TX_ENDS [] = '{
    "End Tx Init D to C point test req",
    "End Tx Init D to C eye sweep req"};
  localparam string RX_ENDS [] = '{
    "End Rx Init D to C point test req",
    "End Rx Init D to C eye sweep req"};
  localparam int GROUP_UI = 8;

  // Enough UI of the pattern to distinguish the bits of every Lane from those
  // of all others
  localparam int LOOK_UI  = 64;

  ucie_env_cfg       cfg;
  virtual link_if    link_vif;
  train_log          log;
  virtual phy_log_if phy_log_vif;

  // Packets of the die that sends the pattern, and of its remote
  uvm_analysis_imp_packet_out #(sb_packet, pattern_checker) packet_out_export;
  uvm_analysis_imp_packet_in  #(sb_packet, pattern_checker) packet_in_export;

  local test_request_t asked;
  local bit            by_receiver;
  local bit            running;

  // Number of testbench patterns ahead of this one
  local int unsigned from_bench;
  local int unsigned requests;
  local int unsigned patterns;
  local int unsigned in_bursts;
  local int unsigned not_as_asked;
  local int unsigned cut_by_test;
  local int unsigned cut_by_end;

  // Number of patterns with a gated clock, and of those whose idle times are
  // known exactly
  local int unsigned rested;
  local int unsigned rested_exactly;
  local int unsigned rests_unseen;

  // State in which the test ran. The state may have ended with its last
  // message
  local ltsm_state_e   tested_in;

  // First UI of the pattern that the die sends
  local logic [UCIE_LANES-1:0] bits [$];

  covergroup pattern_cg with function sample(
    test_request_t asked, bit by_receiver, bit from_bench
  );
    option.per_instance = 1;
    mode_cp: coverpoint asked.burst_mode {
      bins continuous = {0};
      bins bursts     = {1};
    }
    starter_cp: coverpoint by_receiver {
      bins transmitter = {0};
      bins receiver    = {1};
    }
    sender_cp: coverpoint from_bench {
      bins die   = {0};
      bins testbench = {1};
    }
    data_cp: coverpoint asked.data_pattern {
      bins lfsr    = {PATTERN_LFSR};
      bins lane_id = {PATTERN_LANE_ID};
    }
    burst_cp: coverpoint asked.burst iff (asked.burst_mode) {
      bins none   = {0};
      bins whole  = {[1:$]} with (item % WORD_UI == 0);
      bins groups = {[1:$]} with (item % WORD_UI != 0 && item % GROUP_UI == 0);
      bins uneven = {[1:$]} with (item % GROUP_UI != 0);
    }
    idle_cp: coverpoint asked.idle iff (asked.burst_mode) {
      bins none        = {0};
      bins below_frame = {[1:3]};
      bins half_frame  = {4};
      bins clock_on    = {[5:23]};
      bins may_gate    = {[24:$]};
    }
    iterations_cp: coverpoint asked.iterations iff (asked.burst_mode) {
      bins none = {0};
      bins one  = {1};
      bins more = {[2:$]};
    }
    mode_x_starter: cross mode_cp, starter_cp;
    burst_x_sender: cross burst_cp, sender_cp;
  endgroup

  `uvm_component_utils(pattern_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
    pattern_cg        = new();
  endfunction

  task run_phase(uvm_phase phase);
    fork
      if (cfg.shows_released_lanes()) read_bits();
      forever begin
        @(log.state_changed);
        if (running && log.state() == LtsmStateTrainError) check_cut();
      end
    join
  endtask

  // Samples in the middle between two data edges, wherever the clock is. The
  // pattern of an analog PHY is too far from these times to be read.
  local task read_bits();
    realtime ui;
    forever begin
      @(posedge link_vif.tx_valid iff running && bits.size() == 0);
      ui = ucie_env_cfg::exact_ui_ps(link_vif.last_ui) * 1ps;
      #(ui / 2);
      repeat (LOOK_UI) begin
        bits.push_back(link_vif.tx_data);
        #(ui);
      end
    end
  endtask

  function void write_packet_out(sb_packet packet);
    string name;
    if (!packet.is_message()) return;
    name = packet.msg_name();
    if (name inside {TX_ENDS}) check_measured(name);
    if (name inside {test_request_checker::TX_TESTS}) begin
      asked       = packet.data;
      by_receiver = 0;
      requests++;
    end else if (name == CLEAR) begin
      link_vif.clear_pattern();
      from_bench = link_vif.patterns_sent;
      running    = 1;
      tested_in  = log.state();
      bits.delete();
    end else if (running && name inside {ENDS}) begin
      // Last words can still be in flight to the wires when this message is
      // sent, and TRAINERROR turns the Lanes off during them
      if (phy_log_vif.ltsm_state === 5'(LtsmStateTrainError)) check_cut();
      else begin
        running = 0;
        check_pattern();
      end
    end
  endfunction

  function void write_packet_in(sb_packet packet);
    if (!packet.is_message()) return;
    if (packet.msg_name() inside {RX_ENDS}) check_measured(packet.msg_name());
    if (!(packet.msg_name() inside {test_request_checker::RX_TESTS})) return;
    asked       = packet.data;
    by_receiver = 1;
    requests++;
  endfunction

  // No test may end while its pattern is still being measured, as a message
  // unknown to this checker would leave the pattern unjudged without a report
  local function void check_measured(string name);
    if (!running) return;
    running = 0;
    `uvm_error("pattern_missed", $sformatf(
      "expected the length of the pattern before %s in %s, no measurement exists",
      name, tested_in.name()))
  endfunction

  local function void check_pattern();
    bit  by_bench = link_vif.patterns_sent != from_bench;
    int  groups   = (asked.burst + GROUP_UI - 1) / GROUP_UI;
    int  bursts   = asked.iterations;
    int  gap      = asked.idle;
    real ui       = ucie_env_cfg::exact_ui_ps(link_vif.last_ui) * 1ps;
    if (link_vif.cut_in_pattern) begin
      cut_by_test++;
      return;
    end

    // Gap counts from the end of a whole group, and bursts without a gap
    // can't be separated by Valid
    if (asked.burst % GROUP_UI != 0) gap += asked.burst % GROUP_UI - GROUP_UI;
    if (gap <= 0) bursts = 1;
    if (groups == 0 || asked.iterations == 0) bursts = 0;
    groups *= asked.iterations;
    patterns++;
    if (asked.burst_mode) in_bursts++;
    pattern_cg.sample(asked, by_receiver, by_bench);
    if (!by_bench && !can_send(asked)) begin
      if (link_vif.sent_groups != groups || link_vif.sent_bursts != bursts)
        not_as_asked++;
      return;
    end
    if (link_vif.sent_groups != groups || link_vif.sent_bursts != bursts)
      `uvm_error("pattern_count", $sformatf(
        "expected %0d groups in %0d bursts for %p in %s, actual %0d in %0d",
        groups, bursts, asked, log.state().name(), link_vif.sent_groups,
        link_vif.sent_bursts))
    else if (bursts > 1 && (link_vif.shortest_gap < (gap - 0.5) * ui ||
                            link_vif.longest_gap > (gap + 0.5) * ui))
      `uvm_error("pattern_gap", $sformatf(
        "expected %0d UI from group to group in %s, actual %0.1f to %0.1f",
        gap, log.state().name(), link_vif.shortest_gap / ui,
        link_vif.longest_gap / ui))
    if (!by_bench && groups > 0) check_bits(groups);
    if (!by_bench && groups > 0 && cfg.clock_of(log.die_index) == ClkModeGated)
      judge_rests(bursts, gap);
  endfunction

  // Lanes are turned off once a training is given up, even inside a
  // pattern. The part sent before that still has to match the request. Its
  // length isn't defined, and the end of the last group may be missing.
  local function void check_cut();
    int  a_burst = (asked.burst + GROUP_UI - 1) / GROUP_UI;
    int  most    = a_burst * asked.iterations;
    int  gap     = asked.idle;
    real ui      = ucie_env_cfg::exact_ui_ps(link_vif.last_ui) * 1ps;
    running = 0;
    if (link_vif.cut_in_pattern || link_vif.patterns_sent != from_bench ||
        !can_send(asked) || a_burst == 0 || link_vif.sent_groups == 0) return;
    cut_by_end++;
    if (asked.burst % GROUP_UI != 0) gap += asked.burst % GROUP_UI - GROUP_UI;

    // Bursts without a gap can't be separated by Valid
    if (gap <= 0) a_burst = most;
    `uvm_info("pattern_cut", $sformatf("in %s after %0d of %0d groups",
      tested_in.name(), link_vif.sent_groups, most), UVM_LOW)
    check_start(a_burst, most, gap, ui);
  endfunction

  local function void check_start(int a_burst, int most, int gap, real ui);
    int     bursts = (link_vif.sent_groups + a_burst - 1) / a_burst;
    int     need   = rest_need();
    lanes_t wrong  = wrong_lanes(link_vif.sent_groups - 1);
    if (link_vif.sent_bursts != bursts || link_vif.sent_groups > most)
      `uvm_error("pattern_cut_count", $sformatf(
        "expected %0d of %0d groups in %0d bursts for %p in %s, actual %0d bursts",
        link_vif.sent_groups, most, bursts, asked, tested_in.name(),
        link_vif.sent_bursts))
    else if (bursts > 1 && (link_vif.shortest_gap < (gap - 0.5) * ui ||
                            link_vif.longest_gap > (gap + 0.5) * ui))
      `uvm_error("pattern_cut_gap", $sformatf(
        "expected %0d UI from group to group in %s, actual %0.1f to %0.1f",
        gap, tested_in.name(), link_vif.shortest_gap / ui,
        link_vif.longest_gap / ui))
    if (wrong != 0)
      `uvm_error("pattern_cut_bits", $sformatf(
        "expected the spec's bits for data pattern %0d in %s, Lanes 0x%0h differ",
        asked.data_pattern, tested_in.name(), wrong))
    if (cfg.clock_of(log.die_index) == ClkModeGated && link_vif.rests > 0 &&
        link_vif.least_postamble < need)
      `uvm_error("pattern_cut_clock", $sformatf(
        "expected the clock to run %0d UI after the data in %s, actual %0d",
        need, tested_in.name(), link_vif.least_postamble))
  endfunction

  // Long postamble may still be running when the last message of the test
  // arrives
  local function void judge_rests(int bursts, int gap);
    int          need  = rest_need();
    ltsm_state_e state = tested_in;
    realtime     wait_time  = (need + 3 * GROUP_UI - link_vif.idle_edges) *
                         ucie_env_cfg::exact_ui_ps(link_vif.last_ui) * 1ps;
    if (wait_time <= 0) begin
      check_rests(bursts, gap, need, state);
      return;
    end
    fork begin
      realtime pattern = link_vif.t_pattern;
      #(wait_time);
      if (link_vif.t_pattern == pattern) check_rests(bursts, gap, need, state);
      else rests_unseen++;
    end join_none
  endfunction

  // Software's longer postamble applies from the first pattern at the final
  // rate. The patterns before it use the postamble of the spec
  local function int rest_need();
    if (tested_in inside {[LtsmStateValTrainCenter:LtsmStateLinkSpeed]} &&
        cfg.postamble_words[log.die_index] > 0)
      return cfg.postamble_words[log.die_index] * WORD_UI;
    return link_vif.least_postamble_ui();
  endfunction

  // Gated clock stops a fixed time after the last Valid in every training
  // state, and for whole groups of 8 UI. It therefore stops between two bursts
  // if the gap has room for both. An idle time that isn't a whole number of
  // groups can't satisfy both rules, so only the minimum counts there.
  local function void check_rests(
    int bursts, int gap, int need, ltsm_state_e state
  );
    int rests = 1;
    bit exact = 1;
    if (bursts > 1) begin
      exact = gap % GROUP_UI == 0 && gap >= need + GROUP_UI;
      rests = bursts;
    end
    link_vif.count_open_rest();
    rested++;
    if (exact) rested_exactly++;
    if (link_vif.rests == 0 || link_vif.least_postamble < need ||
        (exact && (link_vif.rests != rests || link_vif.most_postamble != need)))
      `uvm_error("pattern_clock", $sformatf(
        {"expected the clock to be idle %0d times, %0d UI after the data each ",
         "time, with %0d bursts and %0d UI between them in %s, actual %0d times ",
         "after %0d to %0d UI"}, rests, need, bursts, gap, state.name(),
        link_vif.rests, link_vif.least_postamble, link_vif.most_postamble))
  endfunction

  // Step for Valid alone has no pattern on the data Lanes, and a package that
  // reverses them carries the pattern of another Lane. A Lane that the test
  // holds at one level carries no pattern.
  local function void check_bits(int groups);
    lanes_t wrong = wrong_lanes(groups);
    if (wrong != 0)
      `uvm_error("pattern_bits", $sformatf(
        "expected the spec's bits for data pattern %0d in %s, Lanes 0x%0h differ",
        asked.data_pattern, tested_in.name(), wrong))
  endfunction

  // Returns the wrong Lanes over the first groups of the pattern
  local function lanes_t wrong_lanes(int groups);
    training_pattern spec    = new(asked.data_pattern);
    int              period  = asked.burst + asked.idle;
    int              a_burst = (asked.burst + GROUP_UI - 1) / GROUP_UI;
    lanes_t          used    = log.tx_lanes() & ~log.stuck;
    lanes_t          wrong   = '0;
    int              stop;
    if (link_vif.crossed || test_request_checker::is_for_valid(tested_in))
      return 0;
    stop = groups / a_burst * period + groups % a_burst * GROUP_UI;
    foreach (bits[i]) begin
      if (i >= period * asked.iterations || i >= stop) break;
      if (i % period < asked.burst) wrong |= (bits[i] ^ spec.next()) & used;
    end
    return wrong;
  endfunction

  // Every training contains tests that run to their end. The training at the
  // end of a run has patterns as well, so a missing pattern in the test's part
  // is judged before it.
  function void judge_none();
    if (requests > 0 && patterns + cut_by_test + cut_by_end == 0)
      `uvm_error("pattern_none", $sformatf(
        "expected a pattern after some of %0d requests, none was measured",
        requests))
  endfunction

  function void check_phase(uvm_phase phase);
    judge_none();
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("patterns_seen", $sformatf(
      {"%0d patterns measured, %0d of them in bursts, %0d that the die can't ",
       "send as requested, %0d left out as the test cut Valid, and %0d as the ",
       "training was given up inside"}, patterns, in_bursts, not_as_asked,
      cut_by_test, cut_by_end), UVM_LOW)
    if (rested > 0)
      `uvm_info("patterns_seen", $sformatf(
        {"the clock's idle times checked for %0d patterns, for %0d of them ",
         "exactly, and not for %0d, as the next pattern started first"},
        rested, rested_exactly, rests_unseen), UVM_LOW)
  endfunction
endclass
