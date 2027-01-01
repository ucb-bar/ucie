// Deasserts one pin of a handshake for a few clocks, which breaks the rules.
// The driver continues as if the pin had stayed asserted.
class layer_broken_level extends uvm_object;
  // Probability in each clock in which a break matters. 0 in every legal
  // run.
  int unsigned       percent;

  realtime           last_break;

  // Last time at which a handshake with a break in it was still active. The
  // pin's clock may be stopped, so this can be long after the break.
  realtime           last_upset;

  local bit          is_upset;
  local int unsigned clocks_up;
  local int unsigned clocks_left;

  localparam int unsigned CLOCKS_MOST = 6;

  // Number of clocks after which an acknowledge belongs to the reasserted
  // level
  localparam int unsigned CLOCKS_TO_SETTLE = 16;

  `uvm_object_utils(layer_broken_level)

  function new(string name = "");
    super.new(name);
  endfunction

  function logic show(logic level, bit may_break);
    if (percent == 0 || level !== 1) clocks_left = 0;
    else if (clocks_left > 0) clocks_left--;
    else if (may_break && happens(percent))
      clocks_left = $urandom_range(CLOCKS_MOST, 1);
    if (clocks_left > 0) begin
      last_break = $realtime;
      is_upset = 1;
    end
    return level && clocks_left == 0;
  endfunction

  // Handshake with the break ends once both pins are low
  function void follow(logic level, logic pin, logic other_pin);
    if (!is_upset) return;
    last_upset = $realtime;

    // Pin with a slow clock shows the break later
    clocks_up = pin === 1 && clocks_left == 0 ? clocks_up + 1 : 0;
    if (level === 0 && pin === 0 && other_pin === 0) is_upset = 0;
  endfunction

  // Acknowledge while the pin is deasserted belongs to an earlier request
  function bit may_be_answered();
    return !is_upset || clocks_up >= CLOCKS_TO_SETTLE;
  endfunction
endclass
