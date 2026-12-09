// Global delay line on TxClkQ: inverted output, delay = OFS_PS + TAP_PS * (number of set Dctrl bits).
module global_delayline_v6 #(
  parameter real OFS_PS = 825.0,  // code 0
  parameter real TAP_PS = 1.6     // per set bit of Dctrl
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
