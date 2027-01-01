// Software resets the controller of one die in a retrain that has already
// dropped half of the Lanes or the rate, before the interfaces are active
// again. The link was up until then, so the die has to report that the link
// went down, and also the change that the hardware made without software. The
// remote is not reset. Its link has to end by its own timeouts.
class ucie_event_retrain_vseq extends ucie_link_event_vseq;
  typedef enum int {EventChangeUnchanged, EventChangeChanged, EventChangeUnknown} event_change_e;

  localparam string BW_CHANGED = "hw_auton_bw_changed";
  localparam string DEGRADE    = "MBTRAIN.REPAIR Apply degrade req";

  // Number of cycles in which a training step has to end, sufficient for the
  // software's sweep
  localparam int      TRAIN_CYCLES = 64000;
  localparam realtime TRAIN_LIMIT  = 3 * TRAIN_CYCLES * CYCLE;
  localparam int      MAX_IN_NS    = 100;
  localparam int      HALF         = UCIE_LANES / 2;

  // States after the change, up to the last one before ACTIVE
  localparam ltsm_state_e FIRST = LtsmStateTxSelfCal;
  localparam ltsm_state_e LAST  = LtsmStateLinkInit;
  localparam ltsm_state_e BETWEEN [] = '{
    LtsmStateRxClkCal, LtsmStateValTrainCenter, LtsmStateDataTrainCenter1, LtsmStateRxDeskew,
    LtsmStateLinkSpeed};

  // Number of steps in the log at the start of the retrain
  local int unsigned steps_before [NUM_DIES];

  `uvm_object_utils(ucie_event_retrain_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    ltsm_state_e states [] = '{FIRST, BETWEEN[$urandom_range(
      BETWEEN.size() - 1)], LAST};
    int          die       = $urandom_range(NUM_DIES - 1);
    fork
      start_memories();
    join_none
    bring_up_and_check();
    judge_width_here();
    num_words = SOME_WORDS;
    if (cfg.wants_only("no_lanes") || cfg.wants_only("no_width")) begin
      if (links_up()) lose_all_lanes(cfg.wants_only("no_width"));
      return;
    end
    states.shuffle();
    foreach (states[i]) begin
      if (!links_up()) return;
      reset_in_retrain(die, states[i]);
      die = NUM_DIES - 1 - die;
    end
  endtask

  // Returns whether the retrain reduces the rate. A link at the lowest rate can
  // only lose Lanes, and one at a higher rate loses the rate if each half has a
  // Lane that doesn't work
  local function bit loses_rate();
    return cfg.rate != Rate4;
  endfunction

  local function ltsm_state_e state_of_change();
    return loses_rate() ? LtsmStateSpeedIdle : LtsmStateRepair;
  endfunction

  local task reset_in_retrain(int die, ltsm_state_e state);
    int     other  = NUM_DIES - 1 - die;
    int     asks   = $urandom_range(NUM_DIES - 1);
    lanes_t broken = lanes_t'(1) << $urandom_range(HALF - 1);
    if (loses_rate()) broken |= lanes_t'(1) << $urandom_range(HALF, 2*HALF - 1);
    send_traffic();
    foreach (cfg.log[i]) begin
      forget_event(i, 1, "with the link up");
      forget_change(i);
      steps_before[i] = cfg.log[i].steps.size();
      p_sequencer.m_down_checker[i].link_error_ok = 1;
    end
    set_waits(other, '{default: WAIT_CYCLES});
    set_training_time(other, TRAIN_CYCLES);
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
      break_wire($urandom_range(NUM_DIES - 1), broken, loses_rate());
      begin
        wait_for_step(die, LtsmStateDataTrainCenter1, 0);
        check_event(die, 1, 0, 0, "in a retrain");
        wait_for_step(die, state, 1);
        #($urandom_range(MAX_IN_NS) * 1ns);
        reset_one(die);
      end
    join
    look_for_event(die, 0, "after a reset in a retrain");
    check_change(die, "after a reset in a retrain");
    mask_interrupt(die);

    end_other(other);
    look_for_event(other, 0, "after the end of its own link");
    check_change(other, "after the end of its own link");
    foreach (cfg.log[i]) begin
      forget_event(i, 0, "with the link down");
      forget_change(i);
    end

    set_waits(other, old_waits);
    restore_training_time(other);
    request(other, LinkDownStays);
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.open_lanes('0);
    hold_in_reset();
    train_links(1);
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (check_link_up("again after a reset in a retrain")) send_traffic();
  endtask

  // One Lane in each half fails permanently, at the lowest rate. The retrain
  // can only fail, so the link goes down without any change of its width or
  // rate. The other direction can have one bad Lane at the same time, for which
  // that die requests a repair. If software requests a repair while the retrain
  // runs, both dies go to MBTRAIN.REPAIR and one of them has no usable width
  // left to report.
  local task lose_all_lanes(bit repair_asked);
    int     die  = $urandom_range(NUM_DIES - 1);
    lanes_t one  = lanes_t'($urandom_range(1)) << $urandom_range(HALF - 1);
    int     asks = $urandom_range(NUM_DIES - 1);
    lanes_t broken = lanes_t'(1) << $urandom_range(HALF - 1) |
                     lanes_t'(1) << $urandom_range(HALF, 2 * HALF - 1);
    realtime began = $realtime;
    if (repair_asked) one = '0;
    send_traffic();
    foreach (cfg.log[i]) begin
      forget_event(i, 1, "with the link up");
      forget_change(i);
      steps_before[i] = cfg.log[i].steps.size();
      p_sequencer.m_down_checker[i].link_error_ok = 1;
      set_training_time(i, TRAIN_CYCLES);
    end
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
      break_wire(die, broken, 0);
      break_wire(NUM_DIES - 1 - die, one, 0);
      if (repair_asked) ask_in_retrain(NUM_DIES - 1 - die);
      begin
        realtime start = $realtime;
        while ((rdi_state(0) != FdiStateLinkError ||
                rdi_state(1) != FdiStateLinkError) &&
               $realtime - start < cfg.train_limit) #(LOOK_TIME);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    #(DOWN_REST);
    foreach (cfg.log[i]) begin
      check_states(i, FdiStateLinkError);
      check_map_kept(i);
      look_for_event(i, 0, "after a retrain that no Lane can pass");
      check_change(i, "after a retrain that no Lane can pass");
      restore_training_time(i);
      p_sequencer.m_down_checker[i].link_error_ok = 0;
    end
    if (!repair_asked) return;
    ask_repair(NUM_DIES - 1 - die, 1);
    if (!cfg.log[die].sent_since(DEGRADE, began) ||
        cfg.log[die].map_sent != LaneMapNoLanes)
      `uvm_error("no_width_case", $sformatf(
        "expected %s to name 000b in %s, its last map is %b",
        ucie_env_cfg::die_name(die), DEGRADE, cfg.log[die].map_sent))
  endtask

  // Request changes the register after the last entry to PHYRETRAIN, so the
  // die leaves MBTRAIN.LINKSPEED for another one
  local task ask_in_retrain(int die);
    int unsigned earlier = cfg.log[die].visits(LtsmStateDataTrainVref);
    realtime     start   = $realtime;
    while (cfg.log[die].visits(LtsmStateDataTrainVref) == earlier &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    ask_repair(die, 0);
  endtask

  local task ask_repair(int die, bit clear);
    ucie_lane_repair_seq seq = ucie_lane_repair_seq::type_id::create("seq");
    seq.lane  = $urandom_range(UCIE_LANES - 1);
    seq.clear = clear;
    start_on(die, seq);
  endtask

  // Reset cuts packets that are on the wires, and no training can complete
  local task reset_one(int die);
    `uvm_info("event_retrain", $sformatf(
      "software resets the Controller of %s in %s, its remote is in %s",
      ucie_env_cfg::die_name(die), cfg.log[die].state().name(),
      cfg.log[NUM_DIES - 1 - die].state().name()), UVM_LOW)
    if (has_changed(die) != EventChangeChanged || rdi_state(die) == FdiStateActive)
      `uvm_error("event_case", $sformatf(
        "expected %s after its change and ahead of ACTIVE, RDI is in %s",
        ucie_env_cfg::die_name(die), rdi_state(die).name()))
    cfg.link_cfg[die].start_cut();
    start_on(die, ucie_hold_reset_seq::type_id::create("hold"));
    cfg.link_cfg[die].end_cut();
    foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
  endtask

  // Die in training gives up after its timeout. A die that had finished
  // before the reset has nothing to wait for, until its Protocol Layer sends a
  // request.
  local task end_other(int die);
    realtime start = $realtime;
    while (rdi_state(die) != FdiStateLinkError &&
           p_sequencer.m_fdi_monitor[die].status != FdiStateActive &&
           $realtime - start < TRAIN_LIMIT) #(LOOK_TIME);
    if (p_sequencer.m_fdi_monitor[die].status == FdiStateActive) leave_unanswered(die);
    else begin
      #(DOWN_REST);
      check_states(die, FdiStateLinkError);
    end
  endtask

  // Training step after the change can also be the second visit to a state
  // in the same retrain
  local task wait_for_step(int die, ltsm_state_e state, bit behind_change);
    realtime start = $realtime;
    while (!is_there(die, state, behind_change) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    if (!is_there(die, state, behind_change))
      `uvm_error("event_case", $sformatf(
        "expected the retrain of %s to get to %s, it is in %s",
        ucie_env_cfg::die_name(die), state.name(),
        cfg.log[die].state().name()))
  endtask

  local function bit is_there(int die, ltsm_state_e state, bit behind_change);
    return cfg.log[die].steps.size() > steps_before[die] &&
           cfg.log[die].state() == state &&
           (!behind_change || has_changed(die) == EventChangeChanged);
  endfunction

  // Determined from the messages of the die in this retrain. If the retrain
  // ends in the state of the change itself, the result is unknown, unless a die
  // reported there that no half of the Lanes is left.
  local function event_change_e has_changed(int die);
    train_log log = cfg.log[die];
    for (int i = steps_before[die]; i < log.steps.size(); i++)
      if (log.steps[i].state == state_of_change()) begin
        if (i + 1 == log.steps.size() ||
            log.steps[i + 1].state inside {LtsmStateTrainError, LtsmStateReset, LtsmStateSbinit})
          return log.map_sent == LaneMapNoLanes || log.map_received == LaneMapNoLanes ?
                 EventChangeUnchanged : EventChangeUnknown;
        return EventChangeChanged;
      end
    return EventChangeUnchanged;
  endfunction

  local task check_change(int die, string when_so);
    event_change_e expected = has_changed(die);
    bit            value;
    read_change(die, value);
    `uvm_info("event_retrain", $sformatf(
      "a change by the hardware reported as %b on %s %s, by its messages %s", value,
      ucie_env_cfg::die_name(die), when_so, expected.name()), UVM_LOW)
    if (expected != EventChangeUnknown && value != (expected == EventChangeChanged))
      `uvm_error("event_bw_changed", $sformatf(
        "expected a change by the hardware reported as %b on %s %s, actual %b",
        expected == EventChangeChanged, ucie_env_cfg::die_name(die), when_so, value))
  endtask

  local task forget_change(int die);
    ucie_status_bit_clear_seq seq =
      ucie_status_bit_clear_seq::type_id::create("seq");
    bit value;
    seq.field = BW_CHANGED;
    start_on(die, seq);
    read_change(die, value);
    if (value)
      `uvm_error("event_bw_changed", $sformatf(
        "expected no change by the hardware on %s once software cleared it",
        ucie_env_cfg::die_name(die)))
  endtask

  local task read_change(int die, output bit value);
    ucie_status_field_seq seq =
      ucie_status_field_seq::type_id::create("seq");
    seq.field = BW_CHANGED;
    start_on(die, seq);
    value = seq.value[0];
  endtask
endclass
