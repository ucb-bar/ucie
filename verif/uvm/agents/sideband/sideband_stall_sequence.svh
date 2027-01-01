// Sends a Stall for one message, which extends the time limit of the design. A
// Stall is no request and no response, so it uses no request slot.
class sideband_stall_sequence extends sideband_base_sequence;
  sideband_msg_e message;

  `uvm_object_utils(sideband_stall_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    send_message(message, MESSAGE_STALL);
  endtask
endclass
