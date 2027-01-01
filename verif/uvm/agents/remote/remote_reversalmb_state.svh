// Detects whether the Lanes arrive in reverse order, and reverses them if so
class remote_reversalmb_state extends remote_exchange_state;
  `uvm_object_utils(remote_reversalmb_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(1, 1, 1, 1);
  endfunction

  protected virtual task run_requester();
    bit has_majority;
    request_plainly(SidebandMsgMbInitReversalMbInitReq);
    send_with_request(has_majority);
    if (!has_majority) begin
      status.is_reversed = 1;
      send_with_request(has_majority);
    end
    if (!has_majority) abandon_handshake("no majority of Lanes in either order");
    request_plainly(SidebandMsgMbInitReversalMbDoneReq);
  endtask

  // Exactly half of the Lanes isn't a majority
  local task send_with_request(output bit has_majority);
    sideband_packet results;
    lane_set_t passing;
    request_plainly(SidebandMsgMbInitReversalMbClearErrorReq);
    transmitter.send_pattern(
        choices.settings_for_detection(StateMbInitReversalMb));
    request(SidebandMsgMbInitReversalMbResultReq, results);
    passing = results.data[DATA_LANES-1:0] & lanes_of(status.full_width());
    has_majority = 2 * $countones(passing) > status.module_lanes();
  endtask

  protected virtual task run_responder();
    sideband_packet packet;
    await_and_answer(SidebandMsgMbInitReversalMbInitReq);
    forever begin
      messages.await({SidebandMsgMbInitReversalMbClearErrorReq,
                      SidebandMsgMbInitReversalMbResultReq,
                      SidebandMsgMbInitReversalMbDoneReq}, packet);
      if (packet.message == SidebandMsgMbInitReversalMbDoneReq) break;
      serve_test(packet);
    end
    answer(packet);
  endtask

  local task serve_test(sideband_packet packet);
    lane_set_t passing;
    if (packet.message == SidebandMsgMbInitReversalMbClearErrorReq) begin
      receiver.start_judging(pattern_settings::continuous(PatternKindLaneId), 1);
      answer(packet);
      return;
    end
    receiver.finish_judging();

    // Lanes that an x8 link doesn't use aren't among the N reported ones
    passing = receiver.judge.data_passes() & lanes_of(status.receive_map);
    answer(packet, 0, 64'(passing));
  endtask

  protected virtual function training_state_e next_state();
    return StateMbInitRepairMb;
  endfunction
endclass
