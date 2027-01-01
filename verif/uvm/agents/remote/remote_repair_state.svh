// Reduces the width to the working Lanes, once per training
class remote_repair_state extends remote_exchange_state;
  local lane_map_e full;
  local bit has_answered_code;

  `uvm_object_utils(remote_repair_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(1, 1, 1, 1);
    full = status.full_width();
    has_answered_code = 0;
  endfunction

  protected virtual task run_requester();
    sideband_packet response;
    request_plainly(SidebandMsgMbTrainRepairInitReq);
    if (choices.width_code_delay != 0) begin
      wait (has_answered_code);
      #(choices.width_code_delay);
    end
    request(SidebandMsgMbTrainRepairApplyDegradeReq, response,
            16'(choices.code_of(status.working_map, status.is_x8())));
    if (status.working_map == LaneMapNone) abandon_handshake("no width left");
    request_plainly(SidebandMsgMbTrainRepairEndReq);
  endtask

  protected virtual task run_responder();
    sideband_packet packet;
    lane_map_e code;
    link_width_s width;
    await_and_answer(SidebandMsgMbTrainRepairInitReq);
    messages.await({SidebandMsgMbTrainRepairApplyDegradeReq}, packet);
    code = status.read_map(packet.message_info[2:0]);
    if (code != LaneMapNone) begin
      width = settle_width(status.working_map, code,
                           choices.full_by(packet.message_info[2:0], full),
                           choices.narrows_at_once);
      status.transmit_map = width.transmit;
      status.receive_map = width.receive;
      status.remote_receive_map =
          status.working_map != full ? status.working_map : code;
      status.remote_transmit_map = code;
      transmitter.drive(1, 1, 1, 1);
    end
    answer(packet);
    has_answered_code = 1;
    if (code == LaneMapNone) abandon_handshake("the design has no width left");
    await_and_answer(SidebandMsgMbTrainRepairEndReq);
  endtask

  protected virtual function training_state_e next_state();
    return StateMbTrainTxSelfCal;
  endfunction
endclass
