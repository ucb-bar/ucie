// Training that breaks off in any of its states, because software resets one
// die, the sideband is silent or a PHY can't run at the rate. Each die that
// still runs has to give up, neither before the time in its registers nor long
// after it. New starts then have to bring the link up.
class ucie_broken_training_vseq extends ucie_link_vseq;
  // Last three are a PHY that switches the receive clock too late, a reset
  // during a change of the rate, and a die that loses its power within a
  // sideband packet
  typedef enum int {
    TrainingBreakOneReset, TrainingBreakSilence, TrainingBreakNoLock, TrainingBreakLateSwitch,
        TrainingBreakRateReset, TrainingBreakHalfPacket
  } training_break_e;

  // Operation of software that can be in progress on an active link
  typedef enum int {BusyReasonRecalibrates, BusyReasonRetrains, BusyReasonGoesDown} busy_reason_e;

  // State of the forwarded clock at the time of the break
  typedef enum int {ClockMomentAnyTime, ClockMomentParked, ClockMomentRuns,
      ClockMomentNoClock} clock_moment_e;

  // Selects the PHY's answer to a new rate as the long delay
  localparam int SLOW_ANSWER = 2;

  // Cycles of the 800 MHz clock that replace the 8 ms of the spec. With a gated
  // clock software sweeps both edge selects in one state, which alone takes
  // longer than the first of these.
  localparam int WAIT_RUNNING = 16000;
  localparam int WAIT_GATED   = 32000;

  // Sweep in every step takes up to 45 us in one state, and with a gated
  // clock above 16 GT/s up to 64 us, as the steps are small there
  localparam int      WAIT_SWEEPS  = 80000;

  // With a gated clock a sweep of every second tap takes up to 341 us in one
  // state, so the list entries with this time use every fourth tap
  localparam int      WAIT_GATED_SWEEPS = 256000;

  // Every time of the spec may be exceeded by half. A die first waits in its
  // state and then for an answer that lets it leave through TRAINERROR.
  localparam int      MOST_WAITS   = 3;

  // Log follows the wires, which show a state later than the die enters it
  localparam realtime LOG_ERROR   = 1us;

  // Die is held in RESET for about 1 us in this testbench. It returns to the
  // first rate there, and the time of the PHY's answer is added to this.
  localparam realtime START_SHOWS = 5us;
  localparam realtime LOOK_TIME   = 10ns;

  // Most states last about this long if software has no work there
  localparam int      MAX_IN_NS   = 500;

  // In some states a sweep or the software keeps a die for much longer
  localparam int      MAX_LONG_NS = 10000;

  // These states end within a few messages, so the break has to follow
  // immediately
  localparam ltsm_state_e SHORT []   = '{LtsmStateLinkInit, LtsmStatePhyRetrain};
  localparam int          SOME_WORDS = 64;

  // Software waits this long for a die that was in LinkError before the other
  // one starts. The time is longer than `link_error_min_cycles`.
  localparam realtime ERROR_TIME  = 12us;

  // RESET represents the pattern that wakes the remote
  localparam ltsm_state_e EARLY [] = '{
    LtsmStateReset, LtsmStateSbinit, LtsmStateParam, LtsmStateCal, LtsmStateRepairClk,
    LtsmStateRepairVal,
    LtsmStateReversalMb, LtsmStateRepairMb};
  localparam ltsm_state_e MIDDLE [] = '{
    LtsmStateValVref, LtsmStateDataVref, LtsmStateSpeedIdle, LtsmStateTxSelfCal, LtsmStateRxClkCal,
    LtsmStateValTrainCenter, LtsmStateValTrainVref};
  localparam ltsm_state_e LATE [] = '{
    LtsmStateDataTrainCenter1, LtsmStateDataTrainVref, LtsmStateRxDeskew, LtsmStateDataTrainCenter2,
    LtsmStateLinkSpeed, LtsmStateRepair, LtsmStateLinkInit};

  // Both states end long before most breaks occur
  localparam ltsm_state_e PASSING [] = '{LtsmStateCal, LtsmStateRepair};
  localparam ltsm_state_e RETRAINING [] = '{
    LtsmStatePhyRetrain, LtsmStateTxSelfCal, LtsmStateDataTrainCenter1, LtsmStateLinkSpeed};

  // These states have a pattern after which the clock parks. UI of the pattern
  // that a receiver still holds must not count in the next training.
  localparam ltsm_state_e PATTERNS [] = '{
    LtsmStateRepairClk, LtsmStateRepairVal, LtsmStateReversalMb, LtsmStateRepairMb,
    LtsmStateRxClkCal,
    LtsmStateValTrainCenter, LtsmStateDataTrainCenter1, LtsmStateLinkSpeed};

  // Clock counts as parked after this long without an edge
  localparam realtime CLOCK_RESTS = 5ns;
  localparam int      MAX_REST_NS = 300;

  // Number of edges of a burst that arrive before the break, up to a few words
  localparam int      MAX_EDGES     = 200;
  localparam realtime PATTERN_LIMIT = 10us;

  // Patterns of the clock and Valid checks have this many edges, so some
  // breaks occur at their very end
  localparam int CLOCK_EDGES = 4096;
  localparam int VALID_EDGES = 1024;

  // Answers of a die that is ready for a pattern. If the remote never receives
  // this answer, its clock stays parked and the die waits for a pattern without
  // an edge.
  typedef struct {ltsm_state_e state; logic [15:0] code;} ready_t;
  localparam int NUM_READY = 9;
  localparam ready_t READY [NUM_READY] = '{
    '{LtsmStateRepairVal, 16'hAA09}, '{LtsmStateReversalMb, 16'hAA0D},
    '{LtsmStateReversalMb, 16'hAA0E}, '{LtsmStateRepairMb, 16'h8A01},
    '{LtsmStateRepairMb, 16'h8A02}, '{LtsmStateValVref, 16'h8A01},
    '{LtsmStateValTrainCenter, 16'h8A01}, '{LtsmStateDataTrainCenter1, 16'h8A01},
    '{LtsmStateDataTrainCenter1, 16'h8A02}};

  localparam int ROUNDS = 4;

  // Approximate duration of the exchange of a recalibration
  localparam int MAX_RECAL_NS = 1500;

  // Number of bits of a header and its data that still arrive. After 64 bits
  // all data is lost.
  localparam int CUTS [] = '{1, 17, 63, 64, 65, 96, 127};

  // Gap between packets is longer than this
  localparam realtime PARKED  = 2500ps;

  // Number of times that a die is reset while both dies still search for each
  // other
  localparam int MANY         = 12;

  // Longest time from the first messages of a retrain, or of a link that goes
  // down, to the break
  localparam int MAX_ASK_NS   = 600;

  // Longest time for the PHY to return the clock to the receiver, and to remove
  // its answer to a new rate
  localparam int MAX_SWITCH_NS = 30000;

  // Both dies get their clocks back at about the same time, since a die that
  // leaves RESET far ahead of the other times out on it
  localparam int MAX_APART_NS  = 5000;

  // Switch that is too late follows the end of the state's time by at most
  // this much
  localparam int MAX_LATE_NS   = 10000;

  localparam int OPCODE_BITS = 5;

  // One open wire in the upper half, which takes the link through REPAIR
  localparam lanes_t OPEN_WIRE  = 1 << (UCIE_LANES - 1);

  // One open wire in each half, for a link that trains on the other half
  localparam lanes_t LOWER_WIRE = 1;
  localparam lanes_t UPPER_WIRE = OPEN_WIRE;

  // Number of bits sent of the packet in which a die loses its power
  local int      cut_bits;

  // Break occurs with the first message of its state
  local bit      in_passing;

  // Edges until the break, or 0 for any number
  local int      edges_seen;

  // Answer that the test removes, for a break without a clock
  local ready_t  unheard;
  local int      wait_cycles;
  local realtime shortest;
  local realtime longest;

  // Time of the first pattern of each die, which no message shows
  local realtime began [NUM_DIES];

  `uvm_object_utils(ucie_broken_training_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    num_words = SOME_WORDS;
    wait_cycles = cfg.clk_mode == ClkModeRunning ? WAIT_RUNNING : WAIT_GATED;
    if (cfg.sweeps_each_step ||
        cfg.clk_mode != ClkModeRunning && cfg.rate > Rate16)
      wait_cycles = WAIT_SWEEPS;
    if (cfg.sweeps_each_step && cfg.clk_mode != ClkModeRunning)
      wait_cycles = WAIT_GATED_SWEEPS;
    shortest = wait_cycles * CYCLE;
    longest  = MOST_WAITS * shortest;
    for (int die = 0; die < NUM_DIES; die++) shorten_waits(die);
    cfg.state_time = shortest;
    if (runs("reset_early"))    break_in_each(EARLY, TrainingBreakOneReset);
    if (runs("reset_first")) repeat (MANY) break_in(LtsmStateSbinit, TrainingBreakOneReset, 0);
    if (runs("half_packet")) foreach (CUTS[i]) begin
      cut_bits = CUTS[i];
      break_in(LtsmStateSbinit, TrainingBreakHalfPacket, 0);
    end
    if (runs("reset_middle"))   break_in_each(MIDDLE, TrainingBreakOneReset);
    if (runs("reset_late"))     break_in_each(LATE, TrainingBreakOneReset);
    if (runs("silence_early"))  break_in_each(EARLY, TrainingBreakSilence);
    if (runs("silence_middle")) break_in_each(MIDDLE, TrainingBreakSilence);
    if (runs("silence_late"))   break_in_each(LATE, TrainingBreakSilence);
    if (runs("passing")) repeat (ROUNDS) begin
      in_passing = 1;
      break_in_each(PASSING, TrainingBreakSilence);
      in_passing = 0;
    end
    if (runs("parked")) begin
      break_in_each(PATTERNS, TrainingBreakOneReset, 0, ClockMomentParked);
      break_in_each(PATTERNS, TrainingBreakSilence, 0, ClockMomentParked);
    end
    if (runs("clock_check")) repeat (MANY) begin
      bit clock_check = $urandom_range(3) > 0;
      edges_seen = $urandom_range(clock_check ? CLOCK_EDGES : VALID_EDGES, 1);
      break_in(clock_check ? LtsmStateRepairClk : LtsmStateRepairVal,
               $urandom_range(1) ? TrainingBreakOneReset : TrainingBreakSilence, 0,
                   ClockMomentRuns);
      edges_seen = 0;
    end

    // Only one of the answers in this state may arrive
    if (cfg.wants_only("speed_idle")) break_in(LtsmStateSpeedIdle, TrainingBreakSilence, 0);
    if (runs("no_clock")) foreach (READY[i]) begin
      unheard = READY[i];
      break_in(READY[i].state, TrainingBreakSilence, 0, ClockMomentNoClock);
    end
    if (runs("in_pattern")) begin
      break_in_each(PATTERNS, TrainingBreakOneReset, 0, ClockMomentRuns);
      break_in_each(PATTERNS, TrainingBreakSilence, 0, ClockMomentRuns);
    end
    if (runs("reset_retrain"))   break_in_each(RETRAINING, TrainingBreakOneReset, 1);
    if (runs("silence_retrain")) begin
      break_in_each(RETRAINING, TrainingBreakSilence, 1);

      // Repair ends long before most breaks occur, so this break follows
      // immediately. The Lane map then has to be the one from before the
      // repair.
      repeat (ROUNDS) begin
        in_passing = 1;
        break_in(LtsmStateRepair, TrainingBreakSilence, 1);
        in_passing = 0;
      end
    end
    if (runs("silence_narrow"))
      foreach (RETRAINING[i]) break_narrow(RETRAINING[i]);
    if (runs("reset_recal")) repeat (ROUNDS) break_busy(BusyReasonRecalibrates);
    if (runs("reset_ask")) repeat (ROUNDS) begin
      break_busy(BusyReasonRetrains);
      break_busy(BusyReasonGoesDown);
    end
    if (runs("switch")) repeat (ROUNDS) break_in(LtsmStateRepairClk, TrainingBreakSilence, 0);
    if (runs("switch_late") && cfg.phy_port[0].answers)
      repeat (ROUNDS) break_in(LtsmStateRepairClk, TrainingBreakLateSwitch, 0);

    // No rate change leads to the first rate
    if (cfg.rate != Rate4 && cfg.phy_port[0].answers) begin
      if (runs("no_lock")) repeat (ROUNDS) break_in(LtsmStateSpeedIdle, TrainingBreakNoLock, 0);
      if (runs("reset_rate"))
        repeat (ROUNDS) break_in(LtsmStateSpeedIdle, TrainingBreakRateReset, 0);
    end
  endtask

  local task shorten_waits(int die);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    seq.cycles = wait_cycles;
    start_on(die, seq);
    set_training_time(die, wait_cycles);
  endtask

  local task break_in_each(
    ltsm_state_e states [], training_break_e break_kind, bit retrain = 0,
    clock_moment_e moment = ClockMomentAnyTime
  );
    states.shuffle();
    foreach (states[i]) begin
      // Running clock no longer parks at the final rate
      if (moment == ClockMomentParked && cfg.clk_mode == ClkModeRunning &&
          states[i] == LtsmStateLinkSpeed) continue;
      break_in(states[i], break_kind, retrain, moment);
    end
  endtask

  local task break_in(
    ltsm_state_e state, training_break_e break_kind, bit retrain,
        clock_moment_e moment = ClockMomentAnyTime
  );
    int      die = $urandom_range(NUM_DIES - 1);

    // Die that was reset can start again while its remote still waits
    bit      at_once = break_kind inside {TrainingBreakOneReset, TrainingBreakHalfPacket} &&
                       $urandom_range(1);
    realtime     broken;
    string       more    = "";
    int unsigned both_ns = $urandom_range(MAX_SWITCH_NS);
    int unsigned hold_ns [NUM_DIES];
    int unsigned late_ns;

    // PHY still holds an older answer, or hasn't given it yet
    bit          stays_up = $urandom_range(1);
    if (at_once) more = ", it starts again at once";
    if (state == LtsmStateRepairClk)
      more = {more, $sformatf(", the clock is held for %0d ns", both_ns)};
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].broken_packets = 0;
    foreach (cfg.phy_port[i]) begin
      cfg.phy_port[i].only_slowest   = break_kind == TrainingBreakNoLock && i == die;
      if (state == LtsmStateRepairClk)
        hold_ns[i] = both_ns + $urandom_range(MAX_APART_NS);
      cfg.phy_port[i].keep_own_clk = state == LtsmStateRepairClk;
    end
    if (break_kind == TrainingBreakLateSwitch) begin
      late_ns = shortest / 1ns + $urandom_range(MAX_LATE_NS);
      cfg.phy_port[die].switch_over_ns = late_ns;
    end
    if (break_kind == TrainingBreakRateReset && !stays_up)
      cfg.phy_port[die].always_slow = SLOW_ANSWER;
    if (!retrain) hold_in_reset();
    fork
      if (retrain) retrain_link();
      else train_link();
      begin
        if (state == LtsmStateRepair) open_a_wire(die);
        if (break_kind inside {TrainingBreakNoLock, TrainingBreakRateReset}) wait_for_rate(die);
        else wait_for_state(die, state);
        if (break_kind == TrainingBreakRateReset && stays_up) wait_for_answer(die);
        if (state == LtsmStateRepairClk && break_kind != TrainingBreakLateSwitch) wait_for_switch();
        if (moment == ClockMomentNoClock) lose_answer(die);
        else if (moment != ClockMomentAnyTime) wait_for_clock(die, moment);
        else if (!(state inside {SHORT}) && !in_passing && break_kind != TrainingBreakHalfPacket)
          #($urandom_range($urandom_range(1) ? MAX_LONG_NS : MAX_IN_NS) * 1ns);
        break_training(die, break_kind);
        broken = $realtime;
        cfg.phy_port[die].always_slow = 0;
        `uvm_info("training_broken", $sformatf(
          "%s of %s requested in %s, it is in %s and its remote in %s%s",
          break_kind.name(), ucie_env_cfg::die_name(die), state.name(),
          cfg.log[die].state().name(),
          cfg.log[NUM_DIES - 1 - die].state().name(), more), UVM_LOW)
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
        if (moment != ClockMomentAnyTime) foreach (cfg.link_cfg[i]) note_burst(i);
      end
    join
    if (at_once) begin
      start_on(die, ucie_leave_reset_seq::type_id::create("leave"));
      start_on(die, ucie_start_seq::type_id::create("start"));
    end
    fork
      // Die can't start before its PHY has switched the clock back
      if (at_once) give_clock_back(die, hold_ns[die]);
      if (!(break_kind inside {TrainingBreakOneReset, TrainingBreakRateReset,
          TrainingBreakHalfPacket}) || at_once)
        wait_until_given_up(die, broken, at_once,
                            at_once ? hold_ns[die] * 1ns : 0);
      wait_until_given_up(NUM_DIES - 1 - die, broken, 0);
    join
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.release_packets();
    foreach (cfg.log[i]) cfg.log[i].cut_off = 0;
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.open_lanes('0);
    foreach (cfg.phy_port[i]) cfg.phy_port[i].only_slowest = 0;
    fork
      start_again(die, break_kind, hold_ns[NUM_DIES - 1 - die] * 1ns);
      give_clock_back(0, hold_ns[0]);
      give_clock_back(1, hold_ns[1]);
    join
    if (cfg.phy_port[die].answers)
      foreach (hold_ns[i]) check_held(i, hold_ns[i], i == die ? late_ns : 0);
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask

  // Software starts an operation on an active link and resets a die before the
  // operation ends. The other die can be in any state at that time, including
  // ACTIVE.
  local task break_busy(busy_reason_e busy_reason);
    int asks  = $urandom_range(NUM_DIES - 1);
    int die   = $urandom_range(NUM_DIES - 1);
    int other = NUM_DIES - 1 - die;
    int most  = busy_reason == BusyReasonRecalibrates ? MAX_RECAL_NS : MAX_ASK_NS;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    foreach (p_sequencer.m_clk_checker[i]) p_sequencer.m_clk_checker[i].watch(0);
    start_busy(asks, busy_reason);
    #($urandom_range(most) * 1ns);
    foreach (p_sequencer.m_recal_checker[i]) p_sequencer.m_recal_checker[i].cut_short();
    break_training(die, TrainingBreakOneReset);
    `uvm_info("training_broken", $sformatf(
      "reset of %s after software of %s started something, %s",
      ucie_env_cfg::die_name(die), ucie_env_cfg::die_name(asks), busy_reason.name()),
      UVM_LOW)
    foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
    if (busy_reason == BusyReasonRecalibrates) wait_until_given_up(other, $realtime, 0);
    else #(longest);
    if (busy_reason == BusyReasonGoesDown) request(asks, LinkDownStays);
    start_again(die, TrainingBreakOneReset);
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask

  local task start_busy(int die, busy_reason_e busy_reason);
    ucie_recal_seq recal = ucie_recal_seq::type_id::create("recal");
    ucie_start_seq redo  = ucie_start_seq::type_id::create("redo");
    recal.cfg        = cfg;
    recal.regs       = p_sequencer.regs[die];
    recal.log        = cfg.log[die];
    recal.only_start = 1;
    redo.field       = "retrain_link";
    case (busy_reason)
      BusyReasonRecalibrates: recal.start(p_sequencer.register_sequencer[die]);
      BusyReasonRetrains:     start_on(die, redo);
      BusyReasonGoesDown:    request(die, $urandom_range(1) ? LinkDownReset
                                                   : LinkDownDisabled);
      default: ;
    endcase
  endtask

  local task give_clock_back(int die, int unsigned after_ns);
    #(after_ns * 1ns);
    cfg.phy_port[die].keep_own_clk = 0;
  endtask

  // Without the hold the die would have no reason to wait in RESET. The new
  // training switches the clock again, so only the longest switch counts.
  local function void check_held(
    int die, int unsigned hold_ns, int unsigned late_ns
  );
    reset_exit_checker seen    = p_sequencer.m_exit_checker[die];
    int                back_ns = hold_ns;

    // A die requests its clock only after the late switch has ended, when part
    // of the hold time has already passed
    if (late_ns > 0) back_ns -= MAX_LATE_NS;
    if (seen.recent_back < back_ns * 1ns || seen.recent_over < late_ns * 1ns)
      `uvm_error("broken_case", $sformatf(
        {"expected the clock of %s switched after %0d ns and back after ",
         "%0d ns, it took %0.0f ns and %0.0f ns"}, ucie_env_cfg::die_name(die),
        late_ns, back_ns, seen.recent_over / 1ns, seen.recent_back / 1ns))
    seen.recent_over = 0;
    seen.recent_back = 0;
  endfunction

  local task train_link();
    fork
      train_links(1);
      note_pattern(0);
      note_pattern(1);
    join
  endtask

  // Link trains on half of its Lanes, so the maps to keep aren't the
  // default ones. A half can't be repaired again, so such a retrain never
  // reaches REPAIR and has to fail in another state.
  local task break_narrow(ltsm_state_e state);
    hold_in_reset();
    foreach (cfg.link_cfg[i])
      cfg.link_cfg[i].link_vif.open_lanes(
        $urandom_range(1) ? LOWER_WIRE : UPPER_WIRE);
    train_links(1);
    if (check_link_up("on half of the Lanes")) break_in(state, TrainingBreakSilence, 1);
  endtask

  local task retrain_link();
    int asks = $urandom_range(NUM_DIES - 1);
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
    join
  endtask

  // Late enough for the software to have centered its clock
  local task open_a_wire(int die);
    wait_for_state(die, LtsmStateDataTrainVref);
    cfg.link_cfg[die].link_vif.open_lanes(OPEN_WIRE);
  endtask

  local task note_pattern(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    @(posedge link_vif.tx_sb_clk);
    began[die] = $realtime;
  endtask

  local task wait_for_state(int die, ltsm_state_e state);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    int unsigned    earlier  = cfg.log[die].visits(state);
    realtime        start    = $realtime;
    if (state == LtsmStateReset) begin
      @(posedge link_vif.tx_sb_clk);
      return;
    end
    while (cfg.log[die].visits(state) == earlier &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    if (cfg.log[die].visits(state) == earlier)
      `uvm_error("broken_case", $sformatf(
        "expected the training to get to %s, it is in %s", state.name(),
        cfg.log[die].state().name()))
  endtask

  // With both directions silent neither die receives the reason of the other
  // one
  local task break_training(int die, training_break_e break_kind);
    if (break_kind == TrainingBreakRateReset)
      `uvm_info("training_broken", $sformatf(
        "the request for a new rate is %b and its answer %b at the reset",
        cfg.phy_port[die].phy_port_vif.rate_req, cfg.phy_port[die].phy_port_vif.rate_ack),
        UVM_LOW)
    if (break_kind inside {TrainingBreakOneReset, TrainingBreakRateReset}) begin
      cfg.link_cfg[die].start_cut();
      start_on(die, ucie_hold_reset_seq::type_id::create("hold"));
      cfg.link_cfg[die].end_cut();
      return;
    end
    if (break_kind == TrainingBreakHalfPacket) begin
      lose_power(die);
      return;
    end
    if (break_kind inside {TrainingBreakNoLock, TrainingBreakLateSwitch}) return;
    foreach (cfg.log[i]) cfg.log[i].cut_off = 1;
    cfg.link_cfg[die].link_vif.lose_packets();
    if (unheard.code != 0 || $urandom_range(1))
      cfg.link_cfg[NUM_DIES - 1 - die].link_vif.lose_packets();
  endtask

  // Wires are cut immediately, and the die is in reset when they are
  // connected again
  local task lose_power(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    wait_in_packet(link_vif);
    cfg.link_cfg[die].start_cut();
    link_vif.sb_dead = 1;
    `uvm_info("training_broken", $sformatf("%0d bits of a packet of %s arrived",
                                  cut_bits, ucie_env_cfg::die_name(die)),
              UVM_LOW)
    start_on(die, ucie_hold_reset_seq::type_id::create("hold"));
    cfg.link_cfg[die].end_cut();
    link_vif.sb_dead = 0;
  endtask

  // Returns once that many bits of a packet with data have been sent
  local task wait_in_packet(virtual link_if link_vif);
    logic [63:0] header = '0;
    int          count;
    bit          payload;
    realtime     last_edge;
    realtime     start  = $realtime;
    while ($realtime - start < cfg.train_limit) begin
      @(negedge link_vif.tx_sb_clk);
      if ($realtime - last_edge > PARKED) begin
        payload = count == $bits(header) && !payload && is_with_data(header);
        count   = 0;
      end
      last_edge = $realtime;
      if (!payload) header[count] = link_vif.tx_sb_data;
      count++;
      if (payload && count + $bits(header) == cut_bits) return;
      if (!payload && count == cut_bits &&
          (count < OPCODE_BITS || is_with_data(header))) return;
    end
    `uvm_error("broken_case", "expected a packet with data, none arrived")
  endtask

  local static function bit is_with_data(logic [63:0] header);
    return header[OPCODE_BITS-1:0] inside {sb_packet::OPS_WITH_DATA};
  endfunction

  // No message shows that a die waits for its own PHY
  local task wait_for_rate(int die);
    virtual phy_port_if phy_port_vif = cfg.phy_port[die].phy_port_vif;
    realtime            start        = $realtime;
    while (!(phy_port_vif.rate_req === 1'b1 && phy_port_vif.rate == cfg.rate) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    if (phy_port_vif.rate != cfg.rate)
      `uvm_error("broken_case", $sformatf(
        "expected %s to request %0d GT/s, it stays at %0d",
        cfg.log[die].get_name(), rate_gts(cfg.rate),
        rate_gts(rate_e'(phy_port_vif.rate))))
  endtask

  // Die that hasn't switched its clock yet has nothing to wait for later
  local task wait_for_switch();
    realtime start = $realtime;
    if (!cfg.phy_port[0].answers) return;
    foreach (cfg.phy_port[i])
      while (cfg.phy_port[i].phy_port_vif.switch_ack !== 1'b1 &&
             $realtime - start < cfg.train_limit) #(LOOK_TIME);
  endtask

  // Returns when the clock that a die sends is in a burst, or has parked after
  // one
  local task wait_for_clock(int die, clock_moment_e moment);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    int             edges = edges_seen > 0 ? edges_seen :
                                             $urandom_range(MAX_EDGES, 1);
    int rest = $urandom_range(MAX_REST_NS);
    bit seen;
    fork begin
      fork
        begin
          repeat (edges) @(link_vif.tx_clk_p);
          if (moment == ClockMomentParked) begin
            wait_for_rest(link_vif);
            #(rest * 1ns);
          end
          seen = 1;
        end
        #(PATTERN_LIMIT);
      join_any
      disable fork;
    end join
    `uvm_info("training_broken", $sformatf("%s, %0d edges and %0d ns, %s",
      moment.name(), edges, rest, seen ? "seen" : "not seen"), UVM_LOW)
    if (!seen)
      `uvm_error("broken_case", $sformatf(
        "expected the clock of %s to be at %s, it wasn't within %0.0f us",
        ucie_env_cfg::die_name(die), moment.name(), PATTERN_LIMIT / 1us))
  endtask

  // Remote waits for the answer and keeps its clock parked
  local task lose_answer(int die);
    virtual link_if link_vif        = cfg.link_cfg[die].link_vif;
    virtual link_if return_link_vif = cfg.link_cfg[NUM_DIES - 1 - die].link_vif;
    realtime        start           = $realtime;
    link_vif.drop_packets(
      sb_packet::match_message(sb_packet::OP_MSG, unheard.code),
      sb_packet::message_bits());
    while (link_vif.sb_dropped == 0 && $realtime - start < PATTERN_LIMIT)
      #(LOOK_TIME);
    if (link_vif.sb_dropped == 0)
      `uvm_error("broken_case", $sformatf(
        "expected %s to send 0x%0h within %0.0f us, it didn't",
        ucie_env_cfg::die_name(die), unheard.code, PATTERN_LIMIT / 1us))
    `uvm_info("training_broken", $sformatf(
      "%s was ready with 0x%0h before its remote was notified, no clock for %0.0f ns",
      ucie_env_cfg::die_name(die), unheard.code,
      ($realtime - return_link_vif.t_clk) / 1ns), UVM_LOW)
  endtask

  // Writing the reset takes some time, so the state of the clock may have
  // changed by then
  local function void note_burst(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    `uvm_info("training_broken", $sformatf(
      "%s sent %0d edges of its last burst, and its clock is idle for %0.0f ns",
      ucie_env_cfg::die_name(die), link_vif.burst_edges,
      ($realtime - link_vif.t_clk) / 1ns), UVM_LOW)
  endfunction

  local task wait_for_rest(virtual link_if link_vif);
    bit moved = 1;
    while (moved) begin
      moved = 0;
      fork begin
        fork
          begin
            @(link_vif.tx_clk_p);
            moved = 1;
          end
          #(CLOCK_RESTS);
        join_any
        disable fork;
      end join
    end
  endtask

  // From here on the PHY holds its answer long after the request has ended
  local task wait_for_answer(int die);
    virtual phy_port_if phy_port_vif = cfg.phy_port[die].phy_port_vif;
    realtime            start        = $realtime;
    cfg.phy_port[die].stay_up_ns = $urandom_range(MAX_SWITCH_NS, MAX_LATE_NS);
    while (!(phy_port_vif.rate_req === 1'b0 && phy_port_vif.rate_ack === 1'b1) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    if (phy_port_vif.rate_ack !== 1'b1)
      `uvm_error("broken_case", {"expected an answer to the new rate of ",
                                 cfg.log[die].get_name(), ", actual none"})
  endtask

  // Some states send nothing before their end. A die is in such a state from
  // the answer that ended the previous one.
  local function realtime entry_time(train_log log);
    string answer;
    if (log.steps.size() < 2) return log.steps[$].start;
    case (log.state())
      LtsmStateCal:       answer = "MBINIT.PARAM configuration resp";
      LtsmStateSpeedIdle: answer = "MBTRAIN.DATAVREF end resp";
      LtsmStateTxSelfCal: answer = "MBTRAIN.SPEEDIDLE done resp";
      default:      return log.steps[$].start;
    endcase

    // For a lower rate and for a retrain the previous state is another one
    if (!log.arrived_since(answer, log.steps[$-1].start))
      return log.steps[$-1].start;
    return log.arrived_at[answer] < log.steps[$].start ?
           log.arrived_at[answer] : log.steps[$].start;
  endfunction

  // For a die that started again the time counts from that start, so only the
  // longest time applies to it. A broken message ends the training at once, as
  // the spec defines it as an internal error. A die that is active has nothing
  // to wait for.
  local task wait_until_given_up(
    int die, realtime broken, bit restarted, realtime held = 0
  );
    ucie_status_field_seq training =
      ucie_status_field_seq::type_id::create("training");
    ucie_status_field_seq link    = ucie_status_field_seq::type_id::create("link");
    train_log             log     = cfg.log[die];
    ltsm_state_e          state   = log.state();
    realtime              entered = entry_time(log);
    realtime              elapsed;
    realtime              starts  = held + START_SHOWS;
    if (cfg.phy_port[die].answers) starts += cfg.phy_port[die].long_ns * 1ns;
    if (state == LtsmStateSbinit || entered < began[die]) entered = began[die];
    training.field = "link_training";

    // New start is visible once the die has left RESET
    if (restarted)
      do start_on(die, training);
      while (!training.value && $realtime - broken < starts);
    if (restarted && !training.value)
      `uvm_error("broken_case", $sformatf(
        "expected %s to train again within %0.0f us of its reset, it doesn't",
        log.get_name(), starts / 1us))
    do start_on(die, training);
    while (training.value && $realtime - broken < held + longest + LOG_ERROR);
    elapsed = $realtime - broken;
    link.field = "link_status";
    start_on(die, link);

    // PHY can have finished while the Adapters still wait for each other
    if (link.value || rdi_state(die) == FdiStateActive) begin
      `uvm_info("training_broken", {log.get_name(), " was through already"}, UVM_LOW)
      return;
    end
    if (training.value)
      `uvm_error("stays_in_training", $sformatf(
        "expected %s to give up in %s within %0.1f us, it still trains",
        log.get_name(), state.name(), longest / 1us))
    else if (!restarted &&
             cfg.link_cfg[NUM_DIES - 1 - die].broken_packets == 0 &&
             $realtime - entered < shortest - LOG_ERROR)
      `uvm_error("waits_full_time_before_giving_up", $sformatf(
        "expected %s to wait %0.1f us in %s, it gave up after %0.1f us",
        log.get_name(), shortest / 1us, state.name(),
        ($realtime - entered) / 1us))
    `uvm_info("training_broken", $sformatf("%s in %s gave up %0.1f us after the break",
                                  log.get_name(), state.name(), elapsed / 1us),
              UVM_LOW)
    if (!restarted) check_map_kept(die);
  endtask

  // Die that wasn't reset starts first and thereby leaves LinkError. It
  // can't send before its PHY returns the clock, and the other die must not
  // have timed out in SBINIT by then.
  local task start_again(int die, training_break_e break_kind, realtime held = 0);
    realtime rest = ERROR_TIME;
    if (held - shortest / 2 > rest) rest = held - shortest / 2;
    fork
      serve_die(NUM_DIES - 1 - die, 1);
      begin
        #(rest);
        serve_die(die, 1);
      end
    join
    check_rate();
    if (links_up()) send_traffic();
    else `uvm_error("training_broken", $sformatf(
      "expected the link up after new starts, the dies are in %s and %s",
      cfg.log[0].state().name(), cfg.log[1].state().name()))
  endtask
endclass
