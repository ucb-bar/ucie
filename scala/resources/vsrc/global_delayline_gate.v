// Behavioral model of `global_delayline_gate`, the TX clock gate on both TX
// clocks: the data clock `TxClk`, and the quadrature clock `TxClkQ` after the
// global delay line (`global_delayline_v6`). From the schematic netlisted
// Dec 1 2026 (dw_2026_tsmc7_ucie3_misc_clocking_ip); the CKBD4 input buffers
// add delay only, which this model leaves out.
//
// `clkEn` is asynchronous to both TX clocks. Three flops on TxClk synchronize
// it, and three more delay it to match the TxClkQ side. Each clock goes
// through a clock gate cell (a latch open while the clock is low, then an AND)
// driven by a flop on the same clock. Every path has a whole period, or ends
// in a flop meant to take a clock crossing. No path has to fit in half a
// period, because at 16 GHz a standard-cell latch may not.
//
// Three flops on TxClkQ take the decision from one of two taps, chosen by
// `clkGateEdgeSel`. The lag is how far TxClkQ rises after TxClk.
//   0: TxClk flop 4. Each TxClkQ pulse follows the TxClk pulse before it.
//   1: TxClk flop 3 through a latch open while TxClk is low, half a period
//      earlier. For a lag under half a period this acts like 0. Above that,
//      each TxClkQ pulse follows the TxClk pulse after it.
// Each tap has a race: the lag at which its change meets a TxClkQ edge. That
// is near 0 for tap 0 and near half a period for tap 1, plus cell delays. At
// the race, a gate change can take effect on either of two TxClkQ pulses, but
// no pulse is cut short. Software sets `clkGateEdgeSel` to 1 when the lag is
// within a quarter period of tap 0's race. While the gate stays open or shut,
// both taps agree, so changing `clkGateEdgeSel` has no effect. This model has
// no delays, so the races are exactly on TxClk's edges.
//
// `rst`, active high and asynchronous (through a BUFFD2), clears every flop but
// the last on each side, which drives the clock gate cell and has its reset
// tied off, and clears the TxClk tap's latch (LNCNQD2). So each output shuts
// on its clock's next rising edge after `rst`, without a runt, and only once
// that clock runs. The intended order is `clkEn` low, both outputs shut, then
// `rst`; the model warns if `rst` rises while either gate is still open.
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
