// Tests the link at its rate. With errors on either side both dies agree on
// fewer Lanes or on a lower rate, and without errors the training is complete
class remote_linkspeed_state extends remote_exchange_state;
  local training_state_e next;

  // Result of the remote's own test once the test is complete
  local bit has_result;
  local bit has_errors;
  local bit requests_lower_rate;

  // Remote has a reason for another retrain, which has priority over the
  // errors of the design
  local bit retrain_requested;

  // Design found errors, so a pending done request is void
  local bit remote_has_errors;

  localparam bit [15:0] STALL = '1;

  `uvm_object_utils(remote_linkspeed_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(1, 1, 1, 1);
    next = StateLinkInit;
    has_result = 0;
    has_errors = 0;
    requests_lower_rate = 0;
    retrain_requested = 0;
    remote_has_errors = 0;
  endfunction

  protected virtual task run_requester();
    sideband_packet response;
    lane_map_e code;
    request_plainly(SidebandMsgMbTrainLinkSpeedStartReq);
    test_link(code);
    has_errors = code != status.transmit_map;
    if (!has_errors) begin
      retrain_requested = status.is_in_retrain &&
                      happens(choices.chained_retrain_percent);
      has_result = 1;
      if (retrain_requested) begin
        request(SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq, response);
        leave_for(StatePhyRetrain);
      end
      finish_without_errors();
      return;
    end
    has_result = 1;
    transmitter.run_clock_free(0);
    request(SidebandMsgMbTrainLinkSpeedErrorReq, response);
    status.is_in_retrain = 0;
    requests_lower_rate = code == LaneMapNone && !choices.keeps_old_width_in_repair;
    if (requests_lower_rate) begin
      request(SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq, response);
      leave_for(StateMbTrainSpeedIdle);
    end
    status.working_map = code;
    request(SidebandMsgMbTrainLinkSpeedExitToRepairReq, response);
    leave_for(StateMbTrainRepair);
  endtask

  // All other pending requests are dropped
  local task leave_for(training_state_e state);
    next = state;
    settle();
  endtask

  local task test_link(output lane_map_e code);
    transmit_test_requester test =
        transmit_test_requester::type_id::create("test");
    share_with(test);
    test.settings = choices.settings_for(PatternKindLfsr);
    test.run();
    code = test.valid_passes ?
           map_of_working_lanes(test.passing_lanes, status.transmit_map,
                                status.is_x8()) : LaneMapNone;
  endtask

  // Stall isn't a response, so the remote continues to wait
  local task finish_without_errors();
    sideband_packet response;
    status.working_map = status.transmit_map;
    if (remote_has_errors) return;
    wait_for(choices.request_delay);
    wait (!status.holds_done_request);
    if (remote_has_errors) return;
    messages.send(SidebandMsgMbTrainLinkSpeedDoneReq);
    do messages.await({SidebandMsgMbTrainLinkSpeedDoneResp}, response);
    while (response.message_info == STALL);
  endtask

  protected virtual task run_responder();
    sideband_packet packet;
    await_and_answer(SidebandMsgMbTrainLinkSpeedStartReq);
    messages.await({SidebandMsgStartTxInitDToCPointTestReq}, packet);
    serve_test(packet);
    forever begin
      messages.await({SidebandMsgMbTrainLinkSpeedDoneReq, SidebandMsgMbTrainLinkSpeedErrorReq,
                      SidebandMsgMbTrainLinkSpeedExitToRepairReq,
                      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
                      SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq}, packet);
      remote_has_errors |= packet.message == SidebandMsgMbTrainLinkSpeedErrorReq;
      wait (has_result);
      case (packet.message)
        SidebandMsgMbTrainLinkSpeedDoneReq: begin
          if (has_errors || retrain_requested) continue;
          answer(packet);
          return;
        end
        SidebandMsgMbTrainLinkSpeedErrorReq: begin
          if (retrain_requested) continue;
          transmitter.run_clock_free(0);
          answer(packet);
          status.is_in_retrain = 0;
        end
        SidebandMsgMbTrainLinkSpeedExitToRepairReq: begin
          if (requests_lower_rate) continue;
          answer(packet);
          leave_for(StateMbTrainRepair);
        end
        SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq: begin
          answer(packet);
          leave_for(StatePhyRetrain);
        end
        default: begin
          answer(packet);
          leave_for(StateMbTrainSpeedIdle);
        end
      endcase
    end
  endtask

  local task serve_test(sideband_packet packet);
    transmit_test_responder test =
        transmit_test_responder::type_id::create("test");
    share_with(test);
    test.run(packet);
  endtask

  protected virtual function training_state_e next_state();
    return next;
  endfunction
endclass
