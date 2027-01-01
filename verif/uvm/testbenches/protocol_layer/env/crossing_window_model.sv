// One direction, from a flop through a synchronizer that may be one edge late
module crossing_window_model (
  input  logic from_clock,
  input  logic to_clock,
  input  logic reset,
  input  logic level,
  output logic is_lately
);
  timeunit 1ns;
  timeprecision 1ps;

  localparam int unsigned EDGES = 4;

  logic was_level;
  logic [$clog2(EDGES + 1)-1:0] edges_left;
  wire leaves = level || was_level;

  assign is_lately = leaves || edges_left != 0;

  always_ff @(posedge from_clock or posedge reset)
    if (reset) was_level <= 0;
    else was_level <= level;

  // Set asynchronously, as the level may change twice between two edges
  always_ff @(posedge to_clock or posedge reset or posedge leaves)
    if (reset) edges_left <= 0;
    else if (leaves) edges_left <= EDGES;
    else if (edges_left != 0) edges_left <= edges_left - 1;
endmodule
