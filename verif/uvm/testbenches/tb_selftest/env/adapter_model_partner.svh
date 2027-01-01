// State machine of the model. Its response to a request for Active may wait
// in the driver for a clock or a credit, and the receiver has to stay open
// until the response is sent
class adapter_model_partner extends sideband_adapter_partner;
  local bit answer_waits;

  `uvm_object_utils(adapter_model_partner)

  function new(string name = "");
    super.new(name);
    new_request_percent = 100;
    keeps_sent_answer = 1;
  endfunction

  function bit may_leave();
    return !answer_waits;
  endfunction

  virtual function void restart();
    super.restart();
    answer_waits = 0;
  endfunction

  // Response that was still waiting when a Retrain began is withdrawn, and
  // sent after the Retrain
  virtual function bit is_stale(planned_message_s message);
    return message.message == SidebandMsgLinkMgmtAdapter0RspActive &&
           message.generation != generation || super.is_stale(message);
  endfunction

  virtual function void note_start(sideband_msg_e message);
    super.note_start(message);
    if (message == SidebandMsgLinkMgmtAdapter0RspActive) answer_waits = 1;
  endfunction

  virtual function void note_departure(sideband_msg_e message);
    super.note_departure(message);
    if (message == SidebandMsgLinkMgmtAdapter0RspActive) answer_waits = 1;
  endfunction

  virtual function void observe(sideband_packet packet);
    super.observe(packet);
    if (packet.direction == SidebandDirectionFromRemote &&
        packet.message == SidebandMsgLinkMgmtAdapter0RspActive) answer_waits = 0;
  endfunction
endclass
