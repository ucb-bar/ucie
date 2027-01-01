// Number of edges for which another clock domain may still act on a level
// that has ended. The checkers have their own counters, so a fault that uses
// this model shows whether those are exact.
module crossing_round_model (
  input  logic control_clock,
  input  logic transmit_clock,
  input  logic reset,
  input  logic level,
  output logic is_lately
);
  timeunit 1ns;
  timeprecision 1ps;

  logic there;
  logic back;

  crossing_window_model way_there (
    .from_clock (control_clock),
    .to_clock (transmit_clock),
    .reset,
    .level,
    .is_lately (there)
  );
  crossing_window_model way_back (
    .from_clock (transmit_clock),
    .to_clock (control_clock),
    .reset,
    .level (there),
    .is_lately (back)
  );
  crossing_window_model way_there_again (
    .from_clock (control_clock),
    .to_clock (transmit_clock),
    .reset,
    .level (back),
    .is_lately
  );
endmodule
