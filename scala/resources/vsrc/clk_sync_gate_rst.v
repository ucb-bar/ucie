// Glitch-free clock gate with a synchronized enable.
module clk_sync_gate_rst(
  input clk_in,
  input enable,
  input rst,
  output clk_gated
);
  // Bits 0-2 synchronize. In the cell: F1, F2 (reset) and F3 (no reset), so a
  // reset shuts the gate on the next rising edge, as a low `enable` does.
  reg [1:0] en_sync_r = 2'b0;
  reg en_sync2 = 1'b0;
  always @(posedge clk_in or posedge rst) begin
    if (rst) en_sync_r <= 2'b0;
    else en_sync_r <= {en_sync_r[0], enable};
  end
  always @(posedge clk_in) en_sync2 <= en_sync_r[1];

  // The clock gate cell: a latch open while the clock is low, then an AND.
  reg en_latched = 1'b0;
  always @(*) begin
    if (!clk_in) en_latched = en_sync2;
  end
  assign clk_gated = clk_in & en_latched;
endmodule
