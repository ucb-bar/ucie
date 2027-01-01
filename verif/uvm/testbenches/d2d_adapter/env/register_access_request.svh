// One register request on its path through the Adapter
class register_access_request extends uvm_object;
  sideband_packet packet;

  // 1 for a request of the Protocol Layer, 0 for one of the remote
  bit is_local;

  realtime arrival;

  // Request arrived before the link was up
  bit came_in_training;

  // Software held the registers in reset while the request was open
  bit met_reset;

  // Time of its answer has been judged
  bit was_judged;

  // Access at the registers, or null if the request didn't reach them
  register_target_access access;
  realtime access_time;

  `uvm_object_utils(register_access_request)

  function new(string name = "");
    super.new(name);
  endfunction

  function bit is_for_link_capability();
    return is_configuration_access(packet.opcode);
  endfunction

  virtual function string convert2string();
    return {is_local ? "Protocol Layer " : "remote ", packet.convert2string()};
  endfunction
endclass
