// Behavioral model of `global_delayline_gate`, the TX clock gate on both TX
// clocks: the data clock `TxClk`, and the quadrature clock `TxClkQ` after the
// global delay line (`global_delayline_v6`).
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
// `rst`, active high and asynchronous, clears every flop, so the gate shuts.
module global_delayline_gate(
  input TxClk,
  input TxClkQ,
  output TxClk_out,
  output TxClkQ_out,
  input clkEn,
  input clkGateEdgeSel,
  input rst
);
  // Bits 0-2 synchronize; bits 3-5 match the TxClkQ side's delay.
  reg [5:0] en_sync = 6'b0;
  always @(posedge TxClk or posedge rst) begin
    if (rst) en_sync <= 6'b0;
    else en_sync <= {en_sync[4:0], clkEn};
  end

  // TxClk's clock gate cell.
  reg en_data = 1'b0;
  always @(*) begin
    if (!TxClk) en_data = en_sync[5];
  end
  assign TxClk_out = TxClk & en_data;

  // TxClkQ's tap: flop 4, or flop 3 through a latch open while TxClk is low.
  reg en_fall = 1'b0;
  always @(*) begin
    if (!TxClk) en_fall = en_sync[2];
  end
  wire en_tap = clkGateEdgeSel ? en_fall : en_sync[3];

  reg [2:0] q_sync = 3'b0;
  always @(posedge TxClkQ or posedge rst) begin
    if (rst) q_sync <= 3'b0;
    else q_sync <= {q_sync[1:0], en_tap};
  end

  // TxClkQ's clock gate cell.
  reg en_q = 1'b0;
  always @(*) begin
    if (!TxClkQ) en_q = q_sync[2];
  end
  assign TxClkQ_out = TxClkQ & en_q;
endmodule
