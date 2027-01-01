// Counts the edges of a data clock before the link is up. Link training
// provides them long before Active, and the design's logic on that clock leaves
// its reset after them.
interface clock_start_if (
  input logic clock,
  input logic reset,

  // Whether only edges during the training count, or all edges after the reset
  input logic needs_training,

  // Link shows that the training has ended
  input logic is_over,

  // Low while the PHY stops the clock
  input logic gate_is_open
);
  timeunit 1ns;
  timeprecision 1ps;

  // The three flops of a reset synchronizer, and one edge by which it may be
  // late
  localparam int unsigned EDGES_NEEDED = 4;

  // First signal lasts from the start to the end of the training. The
  // second one lets the clock run, and a fault only removes this one.
  logic is_training = 0;
  logic is_requested = 0;

  // Clock that stops in LinkError and for the whole Retrain, which no PHY may
  // do
  logic rests_anywhere = 0;

  // Pause in Retrain ends with the first edge after it. The Adapter ensures
  // that edge before the link continues.
  logic is_paused = 0;
  logic is_called_back = 0;

  logic [$clog2(EDGES_NEEDED + 1)-1:0] edges = 0;
  wire is_started = edges == EDGES_NEEDED;

  always @(posedge clock or negedge gate_is_open) is_paused <= !gate_is_open;

  // For the checker, which has its own counter
  clocking monitor_cb @(posedge clock);
    input reset, is_training;
  endclocking

  always @(posedge clock or posedge reset)
    if (reset) edges <= 0;
    else if (!is_started && (is_training || !needs_training))
      edges <= edges + 1;
endinterface
