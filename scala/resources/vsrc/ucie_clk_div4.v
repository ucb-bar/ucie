// Divide-by-16 ripple cascade: four toggle stages, each clocked by the one
// before it, so `clkout_3` is the input divided by 16.
//
// Every stage takes `resetb` asynchronously. The divider has to clear with no
// clock present: a TX delay code is changed by gating the clock off, asserting
// this reset, releasing it, and only then letting the clock run again, so that
// every divider in the PHY restarts on the same first edge afterwards. A reset
// that needed an edge of its own would never be applied inside that window,
// and the stages would come back holding whatever phase they had.
//
// All four stages leave reset at zero and so rise together on the first input
// edge, as the dividers inside the lane tiles do; `Phy` depends on that to keep
// `clkout_3` in step with the tiles, whose words it hands over half a word
// period from the edge they act on.
//
// The reset is a level, as in a flop: while it is low a stage is clear. That
// also covers a reset already low when the simulation starts, which has no
// edge, with the clock stopped. One block drives each stage: Verilator
// mis-schedules a signal that two blocks with different triggers drive.
module ucie_clk_div4(
   input clk, resetb,
   output reg clkout_0, clkout_1, clkout_2, clkout_3
);
   always begin
     if (resetb === 1'b0) begin
       clkout_0 <= 1'b0;
       @(resetb);
     end else begin
       @(posedge clk or negedge resetb);
       if (resetb === 1'b1) clkout_0 <= ~clkout_0;
     end
   end
   always begin
     if (resetb === 1'b0) begin
       clkout_1 <= 1'b0;
       @(resetb);
     end else begin
       @(posedge clkout_0 or negedge resetb);
       if (resetb === 1'b1) clkout_1 <= ~clkout_1;
     end
   end
   always begin
     if (resetb === 1'b0) begin
       clkout_2 <= 1'b0;
       @(resetb);
     end else begin
       @(posedge clkout_1 or negedge resetb);
       if (resetb === 1'b1) clkout_2 <= ~clkout_2;
     end
   end
   always begin
     if (resetb === 1'b0) begin
       clkout_3 <= 1'b0;
       @(resetb);
     end else begin
       @(posedge clkout_2 or negedge resetb);
       if (resetb === 1'b1) clkout_3 <= ~clkout_3;
     end
   end
endmodule
