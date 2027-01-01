// The remote requests a second test while one of its own is pending, which no
// die may do. The spec defines no response, so this test only checks that the
// design doesn't hang. The design continues, or it ends the training at its own
// timeout
class second_test_test extends message_fault_test;
  localparam int unsigned SHARE = 100;

  // Spec allows a state to last 1.5 times its nominal time
  localparam int unsigned LONGEST_PERCENT = 150;

  `uvm_component_utils(second_test_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    prepare_faults();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    exchange_data();
    repeat (EPISODES) request_second();
  endtask

  local task request_second();
    training_state_e state = draw_test_state();
    sideband_msg_e injected_message;
    end_link();
    catcher.start_fault();
    catcher.excuses_all = 1;
    if (!std::randomize(injected_message) with {
          injected_message inside {SidebandMsgStartTxInitDToCPointTestReq,
                           SidebandMsgStartTxInitDToCEyeSweepReq,
                           SidebandMsgStartRxInitDToCPointTestReq,
                           SidebandMsgStartRxInitDToCEyeSweepReq};})
      `uvm_fatal("randomize_failed", "second test")
    spoiler.injected_message = injected_message;
    spoiler.leaves_end_unanswered = 0;
    spoiler.aim(MessageFaultOutOfOrder, state, SidebandMsgLfsrClearErrorReq);
    fork
      begin
        fork
          watch_time();
        join_none
        bring_up_link();
        disable fork;
      end
    join
    if (!spoiler.has_struck)
      `uvm_error("injected_fault_activated", $sformatf("expected a second test in %s",
                                           state.name()))
    spoiler.disarm();
    take_link_down();
    catcher.excuses_all = 0;
  endtask

  // From the second request on, the design has at most its remaining time
  local task watch_time();
    logic [4:0] step;
    @(spoiler.struck);

    // For an injected fault in which the design hangs from there on
    uvm_event_pool::get_global("second_test_comes").trigger();
    step = control_vif.training_step;
    fork
      wait (control_vif.training_step !== step);
      #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD *
        LONGEST_PERCENT / SHARE);
    join_any
    if (control_vif.training_step === step)
      `uvm_error("training_ends_in_time",
                 "expected the design to leave the step, actual still in it")
  endtask

  local function training_state_e draw_test_state();
    training_state_e states[] = '{
        StateMbInitRepairMb, StateMbTrainValTrainCenter, StateMbTrainDataTrainCenter1,
        StateMbTrainDataTrainCenter2, StateMbTrainLinkSpeed};
    return states[$urandom_range(4)];
  endfunction
endclass
