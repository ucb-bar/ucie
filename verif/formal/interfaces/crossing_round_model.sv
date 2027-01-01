// Indicates when another clock domain may still act on the state from before a
// change that had to wait. A level held until it arrives crosses over, its
// answer returns, and only then can the change cross over.

module crossing_round_model #(
  parameter int EDGES = 4
) (
  input logic from_clk,
  input logic from_rst,
  input logic now,
  input logic to_clk,
  input logic to_rst,
  output logic recently_high
);

  logic arrived_at_destination, returned_to_source;
  crossing_window_model #(.EDGES(EDGES)) u_there (
    .from_clk, .from_rst, .now, .to_clk, .to_rst,
        .recently_high(arrived_at_destination));
  crossing_window_model #(.EDGES(EDGES)) u_back (
    .from_clk(to_clk), .from_rst(1'b0), .now(arrived_at_destination),
        .to_clk(from_clk),
    .to_rst(from_rst), .recently_high(returned_to_source));
  crossing_window_model #(.EDGES(EDGES)) u_again (
    .from_clk, .from_rst(1'b0), .now(returned_to_source), .to_clk, .to_rst,
        .recently_high);

endmodule
