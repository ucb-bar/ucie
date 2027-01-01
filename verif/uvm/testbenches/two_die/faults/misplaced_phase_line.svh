// Software mistake that places the clock beyond the late edge of the measured
// eye
class misplaced_phase_line extends phase_line;
  localparam int PAST_THE_EDGE = 2;

  `uvm_object_utils(misplaced_phase_line)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function int pick(int low, int high);
    return high + PAST_THE_EDGE;
  endfunction
endclass
