// Behavioral model of `global_delayline_v6`, the global delay line on the TX
// quadrature clock (TxClkQ). Vout is Vin delayed and INVERTED (6 rows with an
// odd number of inversions each, plus 5 buffers).
//
// Delay = OFS_PS + TAP_PS * (number of set Dctrl bits). Dctrl is a scrambled
// thermometer code, so only the count matters. Post-layout TT, 0.75 V
// (Iris doc): 823 ps at code 0 (722 FF, 1035 SS), 1.62 ps per code at 8 GHz
// (1.57 at 12 GHz), 103 ps at code 64.
//
// The delay is many clock periods long, so it is a transport delay: every
// input edge is queued with its due time and replayed in order, and none is
// swallowed. (A plain `q <= #(delay) Vin` drops edges in Verilator once the
// delay exceeds a pulse.) A change of Dctrl applies to edges entering after it.
module global_delayline_v6 #(
  parameter real OFS_PS = 823.0,  // code 0
  parameter real TAP_PS = 1.62    // per set bit of Dctrl
) (
  input [63:0] Dctrl,
  input Vin,
  output reg Vout
);
  timeunit 1ps;
  timeprecision 1fs;

  real delay;
  always @(*) delay = OFS_PS + TAP_PS * $countones(Dctrl);

  real due_q [$];   // when each queued edge leaves
  logic val_q [$];  // and the value it leaves with
  event pushed;

  initial Vout = 1'b0;

  always @(Vin) begin
    due_q.push_back($realtime + delay);
    val_q.push_back(~Vin);
    -> pushed;
  end

  always begin
    if (due_q.size() == 0) @(pushed);
    else begin
      /* verilator lint_off ZERODLY */
      if (due_q[0] > $realtime) #(due_q[0] - $realtime);
      /* verilator lint_on ZERODLY */
      Vout = val_q.pop_front();
      void'(due_q.pop_front());
    end
  end
endmodule
