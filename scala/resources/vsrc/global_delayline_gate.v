// Glitch-free clock gate for TxClk and the delayed TxClkQ, with clkEn synchronized and aligned across the two clocks.
module global_delayline_gate(
  input TxClk,
  input TxClkQ,
  output TxClk_out,
  output TxClkQ_out,
  input clkEn,
  input clkGateEdgeSel,
  input rst
);
  // Bits 0-2 synchronize; bits 3-5 match the TxClkQ side's delay. In the
  // cell: F1-F4, W1 (bits 0-4, reset) and W2 (bit 5, no reset).
  reg [4:0] en_sync_r = 5'b0;
  reg en_sync5 = 1'b0;
  always @(posedge TxClk or posedge rst) begin
    if (rst) en_sync_r <= 5'b0;
    else en_sync_r <= {en_sync_r[3:0], clkEn};
  end
  always @(posedge TxClk) en_sync5 <= en_sync_r[4];
  wire [5:0] en_sync = {en_sync5, en_sync_r};

  // TxClk's clock gate cell.
  reg en_data = 1'b0;
  always @(*) begin
    if (!TxClk) en_data = en_sync[5];
  end
  assign TxClk_out = TxClk & en_data;

  // TxClkQ's tap: flop 4, or flop 3 through a latch open while TxClk is low
  // and cleared by `rst`.
  reg en_fall = 1'b0;
  always @(*) begin
    if (rst) en_fall = 1'b0;
    else if (!TxClk) en_fall = en_sync[2];
  end
  wire en_tap = clkGateEdgeSel ? en_fall : en_sync[3];

  // G1, G2 (reset) and G3 (no reset).
  reg [1:0] q_sync_r = 2'b0;
  reg q_sync2 = 1'b0;
  always @(posedge TxClkQ or posedge rst) begin
    if (rst) q_sync_r <= 2'b0;
    else q_sync_r <= {q_sync_r[0], en_tap};
  end
  always @(posedge TxClkQ) q_sync2 <= q_sync_r[1];
  wire [2:0] q_sync = {q_sync2, q_sync_r};

  // TxClkQ's clock gate cell.
  reg en_q = 1'b0;
  always @(*) begin
    if (!TxClkQ) en_q = q_sync[2];
  end
  assign TxClkQ_out = TxClkQ & en_q;

  always @(posedge rst)
    if (en_sync5 === 1'b1 || q_sync2 === 1'b1)
      $warning("global_delayline_gate: rst while the gate is open (TxClk %0s, TxClkQ %0s); drop clkEn and let both clocks shut first",
               en_sync5 ? "open" : "shut", q_sync2 ? "open" : "shut");
endmodule
