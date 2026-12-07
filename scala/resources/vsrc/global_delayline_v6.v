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

<<<<<<< HEAD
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
=======
  // Each change of `Vin` reaches `Vout` `delay` later, in a process of its own
  // that takes the level and the delay as the change happens. Verilator got
  // `q_delayed <= #(delay) Vin` wrong: it inverted the clock whenever the delay
  // modulo the clock period was over half a period, or the delay fell by more
  // than that while the clock ran. The level and delay go in as task arguments:
  // Xcelium never ran a `fork` that declared them, and Verilator looped on one
  // that declared them inside its `begin`.
  reg q_delayed = 1'b0;
  task automatic launch(input logic v, input real d);
    fork
      begin
        #(d);
        q_delayed <= v;
      end
    join_none
  endtask
  always @(Vin) launch(Vin, delay);
  assign Vout = q_delayed;
>>>>>>> origin/main
endmodule
