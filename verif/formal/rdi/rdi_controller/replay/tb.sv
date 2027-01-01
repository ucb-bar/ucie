// Replays a trace, holds its inputs until a 24 bit count reaches its maximum,
// and plays the rest
module tb;
  logic clk = 0, por = 1;
  // Signal for each port of the design, and the inputs from the trace, both
  // written by ports.py
  `include "ports.svh"
  logic [23:0] count;
  logic in_reset = 1;
  assign dom_rst = rst_bit || in_reset;
  // Stops the build if a port has no signal here
  RdiControllerView view (.*);
  string name;
  int length, hold, clocks;
  always_comb begin
    case (name)
      "stall": count = view.dut.stallRequester.io_ctrl_timedOut_cycles;
      "clock": count = view.dut.clockRequester.timedOut_cycles;
      "linkerror": begin
        count = view.dut.rdiStateMachine.linkErrorResidencyDone_cycles;
      end
      "request": begin
        count = view.dut.rdiStateMachine.requester.requestExpired_cycles;
      end
      "drain": count = view.dut.drainExpired_cycles;
      default: count = 'x;
    endcase
  end
  task tick(); #1 clk = 1; #1 clk = 0; clocks++; endtask
  initial begin
    if (!$value$plusargs("NAME=%s", name) ||
        !$value$plusargs("LENGTH=%d", length) ||
        !$value$plusargs("HOLD=%d", hold)) $fatal(1, "arguments");
    $readmemh({name, ".hex"}, v);

    // As in prove.tcl, where only the first rule of these tasks holds
    // everywhere
    $assertoff(0, tb.view.u_waits);
    $asserton(0, tb.view.u_waits.assume_rdi_waits_down_holds);

    // Free for the formal tool. The Adapter offers no word here.
    force tb.view.u_fv.lp_offer = 1'b0;
    now = v[0];
    repeat (4) tick();
    in_reset = 0; por = 0;
    for (int i = 0; i < length; i++) begin
      now = v[i];
      tick();
      if (i == hold) begin
        $display("HOLD from clock %0d, count %0d", clocks, count);
        while (count != '1) begin
          tick();
          if (clocks % (1 << 21) == 0) $display("at clock %0d", clocks);
          if (clocks > (1 << 24) + 200) $fatal(1, "count is %h", count);
        end
        repeat (4) tick();
        $display("TOP at clock %0d, count %h", clocks, count);
      end
    end
    $display("END at clock %0d, count %h", clocks, count);

    // Wait that is open at the end is no failure
    $assertkill;
    $finish;
  end
endmodule
