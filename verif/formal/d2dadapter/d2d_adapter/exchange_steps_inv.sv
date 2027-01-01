// Proof helpers for the exchange. Each step finishes within a few clocks once
// it waits for nothing outside the Adapter.
module exchange_steps_inv #(
  parameter int WITHIN = 8
) (
  input logic clk,
  input logic rst,

  // RDI is Active, and FDI isn't in a down state
  input logic rdi_active,
  input logic fdi_down,
  input logic agrees,
  input logic refused,
  input logic success,
  input logic invalid_seen,
  input logic fdi_in_reset,
  input logic clocks_on,
  input logic shown
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int WIDTH = $clog2(WITHIN + 2);
  wire open = rdi_active && !fdi_down;

  // Steps to the result and to FDI
  localparam int STEPS = 3;
  wire [STEPS-1:0] waits = {
    success && fdi_in_reset && clocks_on && !shown,
    refused && !invalid_seen, agrees && !success};
  for (genvar i = 0; i < STEPS; i++) begin : g_step
    logic [WIDTH-1:0] waits_for;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        waits_for <= '0;
      end else begin
        waits_for <= !(open && waits[i]) ? '0 :
          waits_for + WIDTH'(waits_for != '1);
      end
    end

    assert_exchange_steps_inv_in_time: assert property (waits_for < WIDTH'(WITHIN));
  end

  assert_exchange_steps_inv_clocks_stay: assert property (
      open && success && clocks_on |=> clocks_on || !open || !success
  );

endmodule
