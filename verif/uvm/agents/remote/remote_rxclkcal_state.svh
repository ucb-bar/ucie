// Provides a running clock and Track for the design's calibration, and takes
// the time for its own calibration
class remote_rxclkcal_state extends remote_exchange_state;
  `uvm_object_utils(remote_rxclkcal_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(1, 1, 1, 1);
  endfunction

  protected virtual task run_requester();
    request_plainly(SidebandMsgMbTrainRxClkCalStartReq);
    wait_for(choices.calibration_delay);
    request_plainly(SidebandMsgMbTrainRxClkCalDoneReq);
  endtask

  // Design that requested a free-running clock keeps it after this step
  protected virtual task run_responder();
    sideband_packet packet;
    messages.await({SidebandMsgMbTrainRxClkCalStartReq}, packet);
    transmitter.run_clock_free(1);
    transmitter.send_track(1);
    answer(packet);
    messages.await({SidebandMsgMbTrainRxClkCalDoneReq}, packet);
    transmitter.send_track(0);
    transmitter.run_clock_free(status.remote_parameters.requests_running_clock);
    transmitter.wait_until_parked();
    answer(packet);
  endtask

  protected virtual function training_state_e next_state();
    return StateMbTrainValTrainCenter;
  endfunction
endclass
