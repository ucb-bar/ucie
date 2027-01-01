// Reference model of when the mainband receive gate is closed. It is derived
// from the inputs of the receive domain, so a gate stuck open inside the domain
// is still detected. The clock is parked, or the edges after the fall of Active
// have allowed the level to cross. A synchronizer takes three edges, or four if
// a bit arrives late, and at three the echo shows which. With one clock the
// gate closes as Active falls.

module mainband_rx_gate_model #(
  parameter bit SEPARATE = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic active,
  input logic parked,
  input logic echo,

  // Edges since Active last fell, up to 5
  output logic [2:0] edges_since_active,
  output logic shut
);

  always_ff @(posedge clk) begin
    if (rst) edges_since_active <= 3'd5;
    else if (active) edges_since_active <= 3'd0;
    else if (edges_since_active != 3'd5) begin
      edges_since_active <= edges_since_active + 3'd1;
    end
  end
  assign shut = !SEPARATE || parked || edges_since_active >= 3'd4 ||
    edges_since_active == 3'd3 && !echo;

endmodule
