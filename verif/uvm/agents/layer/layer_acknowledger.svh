// Responding side of a four-phase handshake
class layer_acknowledger extends uvm_object;
  bit                acknowledge;
  random_delay       answer_delay;

  // Set by a test to hold an asserted acknowledge
  bit                stays_up;

  local int unsigned clocks_left;
  local bit          is_answering;

  `uvm_object_utils(layer_acknowledger)

  function new(string name = "");
    super.new(name);
  endfunction

  function void restart();
    acknowledge = 0;
    is_answering = 0;
  endfunction

  // With may_rise low, the acknowledge doesn't rise yet, as the stall handshake
  // has to wait for the end of a Flit
  function void step(logic request, bit may_rise = 1);
    if (request === acknowledge) begin
      is_answering = 0;
      return;
    end
    if (acknowledge && stays_up) return;
    if (!is_answering) begin
      is_answering = 1;
      clocks_left = answer_delay.draw();
    end
    if (clocks_left > 0) clocks_left--;
    else if (acknowledge || may_rise) acknowledge = !acknowledge;
  endfunction
endclass
