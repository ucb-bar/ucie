// Training step that consists of tests of one direction, which each die
// starts independently
class remote_test_state extends remote_exchange_state;
  sideband_msg_e start_request;
  sideband_msg_e end_request;

  // Each die tests its own Transmitter here, or otherwise its own Receiver
  bit tests_transmitter;
  bit trains_valid;
  training_state_e next;

  `uvm_object_utils(remote_test_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(1, 1, 1, 1);
  endfunction

  protected virtual task run_requester();
    request_plainly(start_request);
    repeat (choices.draw_test_count()) run_local_test();
    request_plainly(end_request);
  endtask

  local task run_local_test();
    pattern_settings settings = choices.settings_for(
        trains_valid ? PatternKindValid : PatternKindLfsr);
    bit is_sweep = happens(choices.sweep_percent);
    if (tests_transmitter) begin
      transmit_test_requester test =
          transmit_test_requester::type_id::create("test");
      share_with(test);
      test.settings = settings;
      test.is_sweep = is_sweep;
      test.run();
    end else begin
      receive_test_requester test =
          receive_test_requester::type_id::create("test");
      share_with(test);
      test.settings = settings;
      test.is_sweep = is_sweep;
      test.may_find_marginal_phase = is_sweep && !trains_valid;
      test.run();
    end
  endtask

  protected virtual task run_responder();
    sideband_packet packet;
    await_and_answer(start_request);
    forever begin
      messages.await({SidebandMsgStartTxInitDToCPointTestReq,
                      SidebandMsgStartTxInitDToCEyeSweepReq,
                      SidebandMsgStartRxInitDToCPointTestReq,
                      SidebandMsgStartRxInitDToCEyeSweepReq, end_request}, packet);
      if (packet.message == end_request) break;
      serve_test(packet);
    end
    answer(packet);
  endtask

  // The design requests the kind of test that this step defines. The remote
  // responds to other kinds too, and test_request_checker checks the kind
  local task serve_test(sideband_packet packet);
    if (packet.message inside {SidebandMsgStartTxInitDToCPointTestReq,
                               SidebandMsgStartTxInitDToCEyeSweepReq}) begin
      transmit_test_responder test =
          transmit_test_responder::type_id::create("test");
      share_with(test);
      test.trains_valid = trains_valid;
      test.may_find_marginal_lanes = !trains_valid;
      test.run(packet);
    end else begin
      receive_test_responder test =
          receive_test_responder::type_id::create("test");
      share_with(test);
      test.trains_valid = trains_valid;
      test.run(packet);
    end
  endtask

  protected virtual function training_state_e next_state();
    return next;
  endfunction
endclass
