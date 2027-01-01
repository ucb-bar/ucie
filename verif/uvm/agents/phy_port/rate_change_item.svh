// One change of the rate at the controller's pins. A time of 0 means that the
// event hasn't occurred
class rate_change_item extends uvm_sequence_item;
  logic [3:0] rate;
  realtime    request_time;
  realtime    answered;

  // Time of the first lock at or after the response
  realtime    locked;

  // Time at which the response ends
  realtime    over;

  `uvm_object_utils(rate_change_item)

  function new(string name = "");
    super.new(name);
  endfunction

  function bit ready_at(realtime moment);
    return locked > 0 && locked <= moment;
  endfunction
endclass
