// Indicates when another clock domain may still act on the previous state. The
// level leaves from a flop on its own clock and passes through a synchronizer
// of three flops, which may capture it one edge late.

module crossing_window_model #(
  // Three flops plus one late edge. A window of three edges is too short, as a
  // late synchronizer still acts in the fourth.
  parameter int EDGES = 4
) (
  input logic from_clk,
  input logic from_rst,
  input logic now,

  // Receiving clock, which samples the level late and does not sample while in
  // reset
  input logic to_clk,
  input logic to_rst,
  output logic recently_high
);

  logic level_q;
  always_ff @(posedge from_clk or posedge from_rst) begin
    if (from_rst) level_q <= 1'b0;
    else level_q <= now;
  end
  wire level_or_level_q = now || level_q;

  // Set immediately, as a pulse may start and end between two edges
  logic [$clog2(EDGES+1)-1:0] edges_left;
  always_ff @(posedge to_clk or posedge from_rst or posedge level_or_level_q) begin
    if (from_rst) edges_left <= '0;
    else if (level_or_level_q) edges_left <= ($bits(edges_left))'(EDGES);
    else if (edges_left != '0 && !to_rst) edges_left <= edges_left - 1'b1;
  end
  assign recently_high = level_or_level_q || edges_left != '0;

endmodule
