// State in which each die works independently and then sends its done request
class remote_done_state extends remote_exchange_state;
  sideband_msg_e done_request;
  training_state_e next;

  `uvm_object_utils(remote_done_state)

  function new(string name = "");
    super.new(name);
  endfunction

  // Any flow that an earlier state left pending ends once both dies are in this
  // state
  protected virtual function void enter();
    messages.forget_all_but({done_request});
    transmitter.drive(0, 0, 0, 0);
  endfunction

  protected virtual task run_requester();
    request_plainly(done_request);
  endtask

  protected virtual task run_responder();
    await_and_answer(done_request);
  endtask

  protected virtual function training_state_e next_state();
    return next;
  endfunction
endclass
