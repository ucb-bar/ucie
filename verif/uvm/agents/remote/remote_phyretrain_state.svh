// Both dies report the state of their Lanes, and the more severe report
// determines the state in which the training restarts
class remote_phyretrain_state extends remote_exchange_state;
  data_lane_monitor data_monitor;

  local retrain_encoding_e local_encoding;
  local retrain_encoding_e resolved;

  `uvm_object_utils(remote_phyretrain_state)

  function new(string name = "");
    super.new(name);
  endfunction

  // Free-running clock stops in this state as well
  protected virtual function void enter();
    status.is_in_retrain = 1;
    choose_encoding();
    data_monitor.stop_watching();
    transmitter.run_clock_free(0);
    transmitter.drive(1, 1, 1, 1);
  endfunction

  // Failing Lanes that no repair covers require a lower rate, if there is one
  local function void choose_encoding();
    lane_map_e narrower = draw_narrower_map(status.transmit_map,
                                            status.is_x8());
    local_encoding = choices.draw_retrain_encoding();
    status.working_map = status.transmit_map;
    if (local_encoding == RetrainEncodingRepair && narrower == LaneMapNone)
      local_encoding = RetrainEncodingSpeedIdle;
    if (local_encoding == RetrainEncodingSpeedIdle && status.rate == DataRate4Gt)
      local_encoding = RetrainEncodingTxSelfCal;
    if (local_encoding == RetrainEncodingRepair) status.working_map = narrower;
    if (!choices.keeps_old_width_in_repair) return;
    local_encoding = RetrainEncodingRepair;
    status.working_map = LaneMapNone;
  endfunction

  protected virtual task run_requester();
    sideband_packet response;
    request(SidebandMsgPhyRetrainRetrainStartReq, response, 16'(local_encoding));
  endtask

  protected virtual task run_responder();
    sideband_packet packet;
    messages.await({SidebandMsgPhyRetrainRetrainStartReq}, packet);
    resolved = resolve_retrain(
        local_encoding, retrain_encoding_e'(packet.message_info[2:0]));
    answer(packet, 16'(resolved));
  endtask

  protected virtual function training_state_e next_state();
    return state_after_retrain(resolved);
  endfunction
endclass
