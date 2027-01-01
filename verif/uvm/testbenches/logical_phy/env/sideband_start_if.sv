// Time at which the design's current message started at its pins. The strobe's
// enable stays high for a whole message and is low between two
interface sideband_start_if (input logic strobe_enable);
  timeunit 1ns;
  timeprecision 1ps;

  // Larger than any gap between the bits of one message, and smaller than the
  // gap between two messages
  localparam realtime SHORTEST_GAP = 10ns;

  realtime first_bit = 0;
  realtime fell_at = 0;

  always @(negedge strobe_enable) fell_at = $realtime;
  always @(posedge strobe_enable)
    if ($realtime - fell_at > SHORTEST_GAP) first_bit = $realtime;
endinterface
