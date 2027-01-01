// Changes the rate of the Lanes for the next steps, to the highest common rate
// at first and to the next lower one after a speed degrade
class remote_speedidle_state extends remote_exchange_state;
  `uvm_object_utils(remote_speedidle_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(1, 1, 1, 1);
  endfunction

  protected virtual task run_requester();
    if (status.last_state == StateMbTrainDataVref)
      status.rate = status.negotiated_rate;
    else if (status.rate == DataRate4Gt) abandon_handshake("no rate below 4 GT/s");
    else status.rate = data_rate_e'(status.rate - 1);
    wait_for(choices.rate_change_delay);
    request_plainly(SidebandMsgMbTrainSpeedIdleDoneReq);
  endtask

  protected virtual task run_responder();
    await_and_answer(SidebandMsgMbTrainSpeedIdleDoneReq);
  endtask

  protected virtual function training_state_e next_state();
    return StateMbTrainTxSelfCal;
  endfunction
endclass
