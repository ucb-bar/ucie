// One die is requested to go down in the cycles in which its remote's pattern
// wakes it up. It has to stay down or train. Two more outcomes are possible
// between these, in which this die can't have detected yet that a training has
// begun. In the first its request still reaches the remote. In the second the
// die goes down without the remote and breaks the training off, which the
// remote handles as a failed training.
class ucie_down_race_vseq extends ucie_link_vseq;
  localparam realtime LOOK_TIME   = 10ns;

  // Time for a state to get from one interface to the other
  localparam realtime FOLLOW_TIME = 1us;

  // Request follows the first edge of the pattern by this many steps. A
  // step is one cycle of the clock of software's writes. The last step is well
  // after the die has woken up.
  localparam realtime STEP      = 2ns;
  localparam int      LAST_STEP = 512;

  // Steps to try on both sides of the point where the outcome changes
  localparam int      STEPS_NEAR  = 4;

  // Die has been ready for this long when the pattern arrives
  localparam realtime SPARE_TIME  = 1us;

  // Longer than `link_error_min_cycles`
  localparam realtime ERROR_TIME = 12us;
  localparam string   BREAKS_OFF = "TRAINERROR Entry req";
  localparam string   ENDS_IT    = "TRAINERROR Entry resp";

  // Number of edges of each die's sideband clock so far
  local int unsigned sent [NUM_DIES];

  // Number of trials with each of the two outcomes
  local int unsigned reports_seen;
  local int unsigned broken_off;
  local bit          ended_alone;

  // Clocks of software and of the die have no fixed phase, so more rounds
  // near the change cover more of the cases within one clock
  local int unsigned near_rounds = 1;

  // Maximum number of rounds until the run has shown each of the two outcomes
  // in between. Both occur in one clock out of many, so a fixed number of
  // rounds may miss them.
  localparam int unsigned MAX_ROUNDS = 12;
  local bit               needs_both;
  local int unsigned      all_told;
  local int unsigned      all_broken_off;
  local bit               with_polls;
  local bit               came_back;

  // Die's minimum time in RESET had ended well before the pattern arrived
  local bit          ready_first;

  // Last request of the training that a die sent after it had broken off
  local string       late_message;

  `uvm_object_utils(ucie_down_race_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    with_polls = $test$plusargs("WITH_POLLS") != 0;
    needs_both = $test$plusargs("NEEDS_BOTH") != 0;
    void'($value$plusargs("NEAR_ROUNDS=%d", near_rounds));
    fork
      start_memories();
      count_sideband(0);
      count_sideband(1);
    join_none
    bring_up_and_check();
    answer_at_once();
    if (links_up()) meet_the_pattern(LinkDownReset);
    if (links_up()) meet_the_pattern(LinkDownDisabled);
    if (needs_both && (all_told == 0 || all_broken_off == 0))
      `uvm_error("race_case", $sformatf(
        "expected both ends in between, the die notified its remote in %0d and broke off %0d",
        all_told, all_broken_off))
    if (links_up()) send_traffic();
  endtask

  local task count_sideband(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    forever @(posedge link_vif.tx_sb_clk) sent[die]++;
  endtask

  // Die also waits for its PHY before it wakes up. Random delays there would
  // move the time that the race searches for.
  local function void answer_at_once();
    foreach (cfg.phy_port[i]) begin
      cfg.phy_port[i].short_ns     = 0;
      cfg.phy_port[i].long_percent = 0;
    end
  endfunction

  // Finds the step at which the outcome changes, and then tries each step near
  // it
  local task meet_the_pattern(link_down_e down);
    int die  = $urandom_range(NUM_DIES - 1);
    int low  = 0;
    int high = LAST_STEP;
    int trials, trained;
    bit wakes;
    ready_first  = $urandom_range(1);
    reports_seen = 0;
    broken_off   = 0;
    came_back    = 0;
    ask_at(die, down, low, wakes);
    if (wakes)
      `uvm_error("race_case", "expected the die down at the pattern's start")
    ask_at(die, down, high, wakes);
    if (!wakes)
      `uvm_error("race_case", "expected the die to train after the pattern")
    while (high - low > 1) begin
      int middle = (low + high) / 2;
      ask_at(die, down, middle, wakes);
      if (wakes) high = middle;
      else low = middle;
    end
    for (int round = 0; wants_round(round); round++)
      for (int step_index = high - STEPS_NEAR; step_index < high + STEPS_NEAR; step_index++) begin
        ask_at(die, down, step_index, wakes);
        trials++;
        trained += wakes;
      end
    all_told       += reports_seen;
    all_broken_off += broken_off;
    `uvm_info("down_race", $sformatf(
      {"%s requested %s around the remote's pattern, the outcome changes ",
       "%0.0f ns after its first edge, %0d of %0d trials near it trained"},
      ucie_env_cfg::die_name(die), rest_state(down).name(), high * STEP / 1ns,
      trained, trials), UVM_LOW)
    `uvm_info("down_race", $sformatf(
      {"%0d requests were sent before the link was up, a recommendation of the ",
       "spec not followed in a race"}, reports_seen), UVM_LOW)
    `uvm_info("down_race", $sformatf(
      "%0d times the die went down without the remote and broke the training off",
      broken_off), UVM_LOW)
    if (broken_off > 0 && !came_back)
      `uvm_warning("down_race", "no late message, so no new start was shown")
    hold_in_reset();
    train_links(1);
    check_rate();
  endtask

  local function bit wants_round(int round);
    if (round < near_rounds) return 1;
    return needs_both && round < MAX_ROUNDS &&
           (all_told + reports_seen == 0 || all_broken_off + broken_off == 0);
  endfunction

  // Returns whether the die woke up before the request arrived. A link that
  // trains goes down once it is up, on both dies. The remote's Adapter can
  // start the training directly after the reset, so its pattern is awaited from
  // that time on.
  local task ask_at(int die, link_down_e down, int steps, output bit wakes);
    int                other       = NUM_DIES - 1 - die;
    virtual link_if    link_vif    = cfg.link_cfg[other].link_vif;
    int unsigned       earlier [NUM_DIES];
    int unsigned       quiet;
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    realtime           start       = $realtime;
    bit                starts  [NUM_DIES];
    starts[other] = 1;
    ended_alone   = 0;
    foreach (earlier[i]) earlier[i] = p_sequencer.m_down_checker[i].count(down);
    foreach (cfg.log[i]) begin
      p_sequencer.m_down_checker[i].link_error_ok = 1;
      p_sequencer.m_down_checker[i].in_race       = 1;
    end
    hold_in_reset();
    quiet = sent[die];
    fork
      begin
        start_on(die, ucie_leave_reset_seq::type_id::create("leave"));
        if (ready_first) #(cfg.reset_cycles * CYCLE + SPARE_TIME);
        start_on(other, ucie_leave_reset_seq::type_id::create("leave"));
        serve_training(starts);
      end
      begin
        @(posedge link_vif.rx_sb_clk);
        fork
          #(steps * STEP);
          if (!with_polls) lock(p_sequencer.register_sequencer[die]);
        join
        ask_alone(die, down);
        if (!with_polls) unlock(p_sequencer.register_sequencer[die]);
        #(FOLLOW_TIME);
        wakes = sent[die] != quiet;
        if (wakes) wait_down(die, down, earlier);
        else check_states(die, rest_state(down));

        // Without this the trainers would wait for a link
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    `uvm_info("down_race", $sformatf(
      "requested %0.0f ns after the pattern, %s, the request reached its PHY %s",
      steps * STEP / 1ns, wakes ? "the die trained" : "the die stayed down",
      phy_log_vif.asked_at < start ? "never" :
      phy_log_vif.woke_at < start ? "in RESET" :
      $sformatf("%0.2f ns after it left RESET, pl_phyinrecenter %b",
                (phy_log_vif.asked_at - phy_log_vif.woke_at) / 1ns,
                phy_log_vif.asked_in_training)), UVM_LOW)
    if (ended_alone && late_message != "" && !came_back) come_back(die, down);
    request(die, LinkDownStays);
    foreach (cfg.log[i]) begin
      p_sequencer.m_down_checker[i].link_error_ok = 0;
      p_sequencer.m_down_checker[i].in_race       = 0;
    end
  endtask

  // Training polls the same port, and a request that has to wait for a poll
  // arrives many cycles later than the search intends. The port is therefore
  // kept free from the pattern's first edge on, except in the runs that are
  // intended to show both kinds of traffic together.
  local task ask_alone(int die, link_down_e down);
    ucie_protocol_seq seq = ucie_protocol_seq::type_id::create("seq");
    seq.wanted = down;
    seq.cfg    = cfg;
    seq.regs   = p_sequencer.regs[die];
    seq.log    = cfg.log[die];
    seq.start(p_sequencer.register_sequencer[die], this);
  endtask

  local task wait_down(
    int die, link_down_e down, int unsigned earlier [NUM_DIES]
  );
    int      other = NUM_DIES - 1 - die;
    realtime start = $realtime;
    realtime asked = start - FOLLOW_TIME;
    bit      there, was_told;
    while (!there && !was_told && !ended_alone &&
           $realtime - start < cfg.train_limit) begin
      bit told_physical;
      #(LOOK_TIME);
      told_physical = cfg.log[die].sent_since(rdi_request(down), asked);

      // Adapters can agree to go down before they have exchanged their
      // capabilities. Software then never reads a link, but the wires show it.
      if (told_physical && p_sequencer.m_down_checker[die].asked_on_link) begin
        there = 1;
        foreach (earlier[i])
          if (p_sequencer.m_down_checker[i].count(down) == earlier[i]) there = 0;
        continue;
      end
      was_told = told_physical && cfg.log[0].state() == LtsmStateTrainError &&
                    cfg.log[1].state() == LtsmStateTrainError;
      ended_alone = !told_physical &&
                    cfg.log[die].sent_since(BREAKS_OFF, asked) &&
                    rdi_state(other) == FdiStateLinkError;
    end
    #(FOLLOW_TIME);
    if (was_told) check_told(die, down, asked);
    else if (ended_alone) check_broken_off(die, down, asked);
    else begin
      check_went_down(there, {rest_state(down).name(), " after the training"});
      foreach (earlier[i]) check_states(i, rest_state(down));
    end
  endtask

  // Remote still requests its link, so it passes through the state and
  // leaves it immediately
  local function void check_told(int die, link_down_e down, realtime asked);
    int         other   = NUM_DIES - 1 - die;
    fdi_state_e rest    = rest_state(down);
    fdi_monitor monitor = p_sequencer.m_fdi_monitor[other];
    check_states(die, rest);
    check_states(other, FdiStateReset);
    if (!monitor.seen_at.exists(rest) || monitor.seen_at[rest] < asked)
      `uvm_error("race_remote_passes", $sformatf(
        "expected FDI of %s to go through %s, it never did",
        ucie_env_cfg::die_name(other), rest.name()))
    else if (monitor.left_with[rest] != FdiStateActive)
      `uvm_error("race_remote_leaves", $sformatf(
        "expected FDI of %s to leave %s for Active, %s was requested",
        ucie_env_cfg::die_name(other), rest.name(),
        monitor.left_with[rest].name()))
    reports_seen++;
  endfunction

  // Die may go down without notifying the remote only if it was still in
  // RESET when the request arrived. One clock later the remote has to be
  // notified.
  local function void check_broken_off(
    int die, link_down_e down, realtime asked
  );
    int                other       = NUM_DIES - 1 - die;
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    fdi_monitor        monitor     = p_sequencer.m_fdi_monitor[other];
    check_states(die, rest_state(down));
    check_states(other, FdiStateLinkError);
    if (cfg.log[die].sent_since(adapter_request(down), asked))
      `uvm_error("race_adapters_ask",
        "expected no request between the Adapters")
    if (!monitor.seen_at.exists(FdiStateLinkError) ||
        monitor.seen_at[FdiStateLinkError] < cfg.log[die].sent_at[BREAKS_OFF])
      `uvm_error("race_remote_early", $sformatf(
        "expected %s in LinkError only after %s broke the training off",
        ucie_env_cfg::die_name(other), ucie_env_cfg::die_name(die)))
    if (phy_log_vif.asked_in_training || !phy_log_vif.asked_in_reset)
      `uvm_error("race_remote_not_told", $sformatf(
        "expected %s to notify its remote, it had detected the training",
        ucie_env_cfg::die_name(die)))
    check_way_out(die);
    broken_off++;
  endfunction

  // Die waits for the answer to its request before it goes to TRAINERROR.
  // The step in progress may end meanwhile, but the die must not report the
  // link as up.
  local function void check_way_out(int die);
    int                other       = NUM_DIES - 1 - die;
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    realtime           asked       = cfg.log[die].sent_at[BREAKS_OFF];
    realtime           ended       = phy_log_vif.entered_at[LtsmStateTrainError];
    for (int step_index = LtsmStateParam + 1; step_index < LtsmStateTrainError; step_index++) begin
      ltsm_state_e state = ltsm_state_e'(step_index);
      realtime     moved = phy_log_vif.entered_at[step_index];
      if (moved > 0 && (moved < asked || state > LtsmStateRepairMb))
        `uvm_error("race_ends_by_param_exchange", $sformatf(
          "expected %s to break off in MBINIT.PARAM or before, it went to %s",
          ucie_env_cfg::die_name(die), state.name()))
    end
    if (phy_log_vif.showed_link)
      `uvm_error("race_showed_link", $sformatf(
        "expected pl_inband_pres of %s to stay 0, it was 1",
        ucie_env_cfg::die_name(die)))

    // Remote is present all the time, so the exit without an answer after
    // the timeout can't apply here
    if (!cfg.log[die].arrived_since(ENDS_IT, asked) || ended == 0 ||
        ended < cfg.log[die].arrived_at[ENDS_IT])
      `uvm_error("race_no_answer_wait", $sformatf(
        "expected %s in TRAINERROR after the answer to its request",
        ucie_env_cfg::die_name(die)))
    late_message = "";
    foreach (cfg.log[die].sent_at[name]) begin
      realtime sent_time = cfg.log[die].sent_at[name];
      if (sent_time <= asked || name == BREAKS_OFF || !is_request(name)) continue;
      late_message = name;
      if (cfg.log[other].sent_since(answer_to(name), sent_time))
        `uvm_error("race_late_answer", $sformatf(
          "expected no answer to %s from %s in TRAINERROR", name,
          ucie_env_cfg::die_name(other)))
    end
  endfunction

  local static function bit is_request(string name);
    return name.len() > 4 && name.substr(name.len() - 4, name.len() - 1) ==
                             " req";
  endfunction

  local static function string answer_to(string name);
    return {name.substr(0, name.len() - 4), "resp"};
  endfunction

  // Neither die may be stuck. Software starts both again, without a reset.
  local task come_back(int die, link_down_e down);
    int    other = NUM_DIES - 1 - die;
    string after = late_message;
    came_back = 1;
    request(die, LinkDownStays);
    #(ERROR_TIME);
    start_on(other, ucie_start_seq::type_id::create("start"));
    fork
      serve_die(0, 1);
      serve_die(1, 1);
    join
    check_rate();
    if (!check_link_up("again without a reset")) return;
    `uvm_info("down_race", $sformatf(
      "both dies came up again after %s broke off for %s and still sent %s",
      ucie_env_cfg::die_name(die), rest_state(down).name(), after), UVM_LOW)
  endtask

  // Conditional expression with two strings of different length would pad the
  // shorter one
  local static function string rdi_request(link_down_e down);
    if (down == LinkDownReset) return "LinkMgmt.RDI.Req.LinkReset";
    return "LinkMgmt.RDI.Req.Disable";
  endfunction

  local static function string adapter_request(link_down_e down);
    if (down == LinkDownReset) return "LinkMgmt.Adapter0.Req.LinkReset";
    return "LinkMgmt.Adapter0.Req.Disable";
  endfunction
endclass
