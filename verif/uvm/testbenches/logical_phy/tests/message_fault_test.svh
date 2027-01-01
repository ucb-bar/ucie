// Remote loses, delays, repeats or breaks one message of a training, or
// ends the training there. The design must continue where the spec requires it,
// must time out otherwise, and must come up afterwards
class message_fault_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 6;

  // States with training messages, and the possible faults of a message
  localparam int unsigned STATES = 22;
  localparam int unsigned FAULTS = 10;
  localparam int unsigned WALK_EPISODES = 10;
  localparam int unsigned FORBIDDEN_EPISODES = 2;

  // Percentage of cases with a request that this package or rate doesn't allow
  protected int unsigned forbidden_percent = 25;

  local int unsigned turn;
  local message_fault_e fault_in_turn;

  protected message_spoiler spoiler;
  protected broken_message_catcher catcher;

  `uvm_component_utils(message_fault_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Remote waits as long as the slowest die may, so the design times out
  // first
  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.remote.extra_residency_percent = remote_choices::EXTRA_RESIDENCY_MOST;
    cfg.remote.repair_percent = PERCENT;
    cfg.sideband.error_injection_enabled = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    prepare_faults();
    super.run_stimulus();

    // States of a Retrain also report their number of messages
    retrain_link();
    bring_up_link();
    cfg.remote.repair_percent = 0;
    exchange_data();
    if (walks_faults()) begin
      forbidden_percent = 0;
      turn = $get_initial_random_seed() * WALK_EPISODES;
      repeat (WALK_EPISODES) run_episode();
      forbidden_percent = PERCENT;
      repeat (FORBIDDEN_EPISODES) run_episode();
    end else
      repeat (EPISODES) run_episode();
  endtask

  // This test breaks each state in each way within 24 consecutive seeds. Tests
  // derived from it select differently
  local function bit walks_faults();
    return get_type_name() == "message_fault_test";
  endfunction

  protected function void prepare_faults();
    env.corrupted_messages.may_miss_messages = 1;
    spoiler = env.remote.messages.spoiler;
    catcher = broken_message_catcher::type_id::create("catcher");
    catcher.spoiler = spoiler;
    uvm_report_cb::add(null, catcher);
  endfunction

  protected task retrain_link();
    env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
  endtask

  protected virtual task run_episode();
    bit is_forbidden = happens(forbidden_percent);
    training_state_e state =
        !is_forbidden ? draw_state() :
        $urandom_range(1) ? StateMbTrainRepair : StateMbTrainRxClkCal;
    message_fault_e fault = is_forbidden ? MessageFaultOutOfOrder :
                                           draw_fault(state);
    int unsigned failed_before;
    bit needs_retrain = state inside {StatePhyRetrain, StateMbTrainRepair};

    // Repair disables Lanes, so it requires a link with all Lanes
    if (state != StatePhyRetrain) end_link();
    if (state == StateMbTrainRepair) begin
      bring_up_link();
      cfg.remote.repair_percent = PERCENT;
    end
    spoiler.injected_message = is_forbidden ? forbidden_in(state) : draw_unexpected_message();
    spoiler.leaves_end_unanswered = $urandom_range(1);
    failed_before = env.training_ends.trainings_failed;
    catcher.start_fault();
    arm_fault(fault, state);
    if (needs_retrain) retrain_link();
    bring_up_link();
    cfg.remote.repair_percent = 0;
    judge_episode(env.training_ends.trainings_failed - failed_before);
    spoiler.disarm();
    if (spoiler.has_open_outcome()) begin
      take_link_down();
      bring_up_link();
    end
    exchange_data();
  endtask

  protected virtual function void arm_fault(message_fault_e fault,
                                            training_state_e state);
    spoiler.arm(fault, state);
  endfunction

  protected function void judge_episode(int unsigned failed);
    string episode = $sformatf("%s of %s in %s", spoiler.fault.name(),
                               spoiler.struck_message.name(),
                               spoiler.state.name());
    if (spoiler.fault == MessageFaultOutOfOrder)
      episode = {episode, ", after ", spoiler.injected_message.name()};
    if (!spoiler.has_struck)
      `uvm_error("injected_fault_activated", $sformatf("expected a fault in %s",
                                           spoiler.state.name()))
    else if (spoiler.is_harmless() && failed > 0)
      `uvm_error("injected_fault_tolerated", $sformatf("expected the link after %s",
                                             episode))
    else if (!spoiler.is_harmless() && !spoiler.has_open_outcome() &&
             failed == 0)
      `uvm_error("injected_fault_detected", $sformatf("expected TRAINERROR after %s",
                                            episode))
    `uvm_info("link_error_episode", $sformatf("%s, %0d trainings failed", episode, failed),
              UVM_LOW)
  endfunction

  protected virtual function training_state_e draw_state();
    training_state_e states[$];
    if (walks_faults()) begin
      training_state_e state = next_in_walk();
      if (spoiler.messages_in.exists(state)) return state;
    end
    foreach (spoiler.messages_in[state]) states.push_back(state);
    return states[$urandom_range(states.size() - 1)];
  endfunction

  // PHYRETRAIN follows the states in a row, with the link itself between them
  local function training_state_e next_in_walk();
    int unsigned place = turn % STATES;
    fault_in_turn = message_fault_e'((turn / STATES + place) % FAULTS);
    turn++;
    return place == STATES - 1 ? StatePhyRetrain :
                                 training_state_e'(32'(StateSbInit) + place);
  endfunction

  protected virtual function message_fault_e draw_fault(training_state_e state);
    message_fault_e fault;
    if (state == StateLinkInit)
      return $urandom_range(1) ? MessageFaultNeverSent : MessageFaultRepeated;
    if (walks_faults()) return fault_in_turn;
    if (!std::randomize(fault) with {
          !(fault inside {MessageFaultPowerLoss, MessageFaultUndefinedValue});})
      `uvm_fatal("randomize_failed", "fault")
    return fault;
  endfunction

  // Two requests need a package or a rate that this link doesn't have
  local function sideband_msg_e forbidden_in(training_state_e state);
    return state == StateMbTrainRepair ? SidebandMsgMbTrainRepairApplyRepairReq :
                                     SidebandMsgMbTrainRxClkCalTcknLShiftReq;
  endfunction

  // Second test within a pending one isn't covered here. It has a separate
  // test, because no die may request it and the spec defines no response
  local function sideband_msg_e draw_unexpected_message();
    sideband_message_table messages = sideband_message_table::get();
    sideband_msg_e injected_message;
    do if (!std::randomize(injected_message)) `uvm_fatal("randomize_failed", "intruder")
    while (!messages.is_training_request(injected_message) &&
           !messages.is_training_response(injected_message) ||
           injected_message inside {SidebandMsgTrainErrorEntryReq,
                            SidebandMsgStartTxInitDToCPointTestReq,
                            SidebandMsgStartTxInitDToCEyeSweepReq,
                            SidebandMsgStartRxInitDToCPointTestReq,
                            SidebandMsgStartRxInitDToCEyeSweepReq});
    return injected_message;
  endfunction
endclass
