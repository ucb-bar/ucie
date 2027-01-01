// Raises pl_stallreq in the clock in which lp_stallack falls. The flop between
// the two pins is in the Upper Layer, so an Adapter may have a combinational
// path between them. The driver continues the request one clock later.
interface stall_again_if (
  input logic reset,
  input logic lp_stallack,
  output wire pl_stallreq
);
  timeunit 1ns;
  timeprecision 1ps;

  logic is_armed = 0;

  // Stronger than the driver, which still drives the pin to 0 at that time
  assign (supply1, highz0) pl_stallreq = is_armed && !reset && !lp_stallack;
endinterface
