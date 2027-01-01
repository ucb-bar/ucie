// Requesting side of a clock ungating handshake, shared by all users in one
// layer that need the other layer's clock
class layer_clock_request extends uvm_object;
  bit                request;
  bit                is_tied_high;
  random_delay       release_delay;

  local bit          is_needed;
  local logic        acknowledged;
  local int unsigned clocks_to_release;
  local int unsigned clocks_held_back;

  `uvm_object_utils(layer_clock_request)

  function new(string name = "");
    super.new(name);
  endfunction

  function void restart();
    request = is_tied_high;
    is_needed = 0;
    acknowledged = 0;
    clocks_held_back = 0;
  endfunction

  // Has to be the first call in each clock
  function void observe(logic acknowledge);
    acknowledged = acknowledge;
    is_needed = 0;
    if (clocks_held_back > 0) clocks_held_back--;
  endfunction

  // For a pin that is asserted before the clock is requested. A request that is
  // already asserted stays.
  function void hold_back(int unsigned clocks);
    if (!request) clocks_held_back = clocks;
  endfunction

  // Called by each user in each clock in which it needs the clock. The request
  // may rise in that same clock, but not before the previous acknowledge has
  // fallen.
  function void need();
    is_needed = 1;
    if (!request && acknowledged === 0 && clocks_held_back == 0) begin
      request = 1;
      clocks_to_release = release_delay.draw();
    end
  endfunction

  function bit is_requested();
    return request;
  endfunction

  function bit is_granted();
    return request && acknowledged === 1;
  endfunction

  // Has to be the last call in each clock
  function void settle();
    if (is_needed || is_tied_high || !is_granted()) return;
    if (clocks_to_release > 0) clocks_to_release--;
    else request = 0;
  endfunction
endclass
