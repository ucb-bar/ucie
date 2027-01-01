// Packet created while a condition holds may still be in flight after the
// condition has ended. This output stays high for as long as that can take.

module seen_lately #(
  parameter int WINDOW = 1
) (
  input logic clk,
  input logic rst,
  input logic now,

  // Path is stalled in this cycle, so the cycle doesn't count
  input logic held_up,

  // Anything still in flight belongs to a Link or an exchange that has ended
  input logic clear,
  output logic lately
);

  localparam int WIDTH = $clog2(WINDOW + 1);
  logic [WIDTH-1:0] left;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) left <= '0;
    else if (now) left <= WIDTH'(WINDOW);
    else if (clear) left <= '0;
    else if (left != '0 && !held_up) left <= left - 1'b1;
  end
  assign lately = now || left != '0 && !clear;

endmodule
