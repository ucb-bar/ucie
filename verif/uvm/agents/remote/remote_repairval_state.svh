// Checks that Valid arrives. The Transmitter of Valid is enabled only for the
// pattern
class remote_repairval_state extends remote_exchange_state;
  localparam int unsigned DETECTED_BIT = 0;

  `uvm_object_utils(remote_repairval_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(1, 0, 1, 1);
  endfunction

  protected virtual task run_requester();
    sideband_packet results;
    request_plainly(SidebandMsgMbInitRepairValInitReq);
    transmitter.drive(1, 1, 1, 1);
    transmitter.send_pattern(pattern_settings::continuous(PatternKindValid));
    if (choices.holds_valid_after_pattern) transmitter.wait_until_parked();
    else begin
      transmitter.drive(1, 0, 1, 1);
      #(choices.valid_release_groups * transmitter.group_time());
      if (transmitter.is_busy()) transmitter.drive(1, 1, 1, 1);
      transmitter.wait_until_parked();
    end
    transmitter.drive(1, 0, 1, 1);
    request(SidebandMsgMbInitRepairValResultReq, results);
    if (!results.message_info[DETECTED_BIT])
      abandon_handshake("the design doesn't detect Valid");
    request_plainly(SidebandMsgMbInitRepairValDoneReq);
  endtask

  protected virtual task run_responder();
    sideband_packet packet;
    bit [15:0] info = '0;
    messages.await({SidebandMsgMbInitRepairValInitReq}, packet);
    receiver.start_judging(pattern_settings::continuous(PatternKindValid), 1);
    answer(packet);
    messages.await({SidebandMsgMbInitRepairValResultReq}, packet);
    receiver.finish_judging();
    info[DETECTED_BIT] = receiver.judge.valid_passes();
    answer(packet, info);
    await_and_answer(SidebandMsgMbInitRepairValDoneReq);
  endtask

  protected virtual function training_state_e next_state();
    return StateMbInitReversalMb;
  endfunction
endclass
