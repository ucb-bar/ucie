// Local tuner requests each of the four kinds of test from the design. The
// remote loses one message of the test, so that the design ends the training,
// and the message arrives after the response to the end. It must not start any
// activity
class late_test_message_test extends message_fault_test;
  typedef struct {
    bit is_on_receiver;
    bit is_sweep;
    sideband_msg_e message;
  } case_s;

  // All messages that a test of the design waits for
  localparam case_s CASES[17] = '{
      '{0, 0, SidebandMsgStartTxInitDToCPointTestResp},
      '{0, 0, SidebandMsgLfsrClearErrorResp},
      '{0, 0, SidebandMsgTxInitDToCResultsResp},
      '{0, 0, SidebandMsgEndTxInitDToCPointTestResp},
      '{0, 1, SidebandMsgStartTxInitDToCEyeSweepResp},
      '{0, 1, SidebandMsgLfsrClearErrorResp},
      '{0, 1, SidebandMsgTxInitDToCResultsResp},
      '{0, 1, SidebandMsgEndTxInitDToCEyeSweepResp},
      '{1, 0, SidebandMsgStartRxInitDToCPointTestResp},
      '{1, 0, SidebandMsgLfsrClearErrorReq},
      '{1, 0, SidebandMsgRxInitDToCTxCountDoneReq},
      '{1, 0, SidebandMsgEndRxInitDToCPointTestResp},
      '{1, 1, SidebandMsgStartRxInitDToCEyeSweepResp},
      '{1, 1, SidebandMsgLfsrClearErrorReq},
      '{1, 1, SidebandMsgRxInitDToCResultsReq},
      '{1, 1, SidebandMsgRxInitDToCSweepDoneWithResults},
      '{1, 1, SidebandMsgEndRxInitDToCEyeSweepResp}};

  `uvm_component_utils(late_test_message_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    int unsigned order[$size(CASES)];
    foreach (order[i]) order[i] = i;
    order.shuffle();
    prepare_faults();
    env.tuner.runs_tests = 1;
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    env.tuner.sweeps = 1;
    end_link();
    bring_up_link();
    exchange_data();
    foreach (order[i]) run_case(CASES[order[i]]);
  endtask

  local task run_case(case_s wanted);
    training_state_e state = draw_state_for(wanted.is_on_receiver);
    end_link();
    env.tuner.sweeps = wanted.is_sweep;
    catcher.start_fault();
    spoiler.leaves_end_unanswered = 0;
    spoiler.aim(MessageFaultSentAfterState, state, wanted.message);
    `uvm_info("late_message", $sformatf("%s of a %s in %s",
        wanted.message.name(), wanted.is_sweep ? "sweep" : "point test",
        state.name()), UVM_LOW)
    bring_up_link();
    if (!spoiler.has_struck)
      `uvm_error("injected_fault_activated", $sformatf("expected a late %s in %s",
                                           wanted.message.name(), state.name()))
    spoiler.disarm();
  endtask

  // Each of these steps tests one side only
  local function training_state_e draw_state_for(bit is_on_receiver);
    training_state_e of_receiver[] = '{
        StateMbTrainValVref, StateMbTrainDataVref, StateMbTrainValTrainVref,
        StateMbTrainDataTrainVref, StateMbTrainRxDeskew};
    training_state_e of_transmitter[] = '{
        StateMbTrainValTrainCenter, StateMbTrainDataTrainCenter1,
        StateMbTrainDataTrainCenter2};
    return is_on_receiver ? of_receiver[$urandom_range(4)] :
                            of_transmitter[$urandom_range(2)];
  endfunction
endclass
