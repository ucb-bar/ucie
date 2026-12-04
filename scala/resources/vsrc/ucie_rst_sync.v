module ucie_rst_sync (
  input  clk,
  input  rstbAsync,
  output rstbSync
);
  reg [2:0] ff;

  // Three flops with an asynchronous reset. The reset is a level, as in a
  // flop: while it is low the flops are clear. That also covers a reset
  // already low when the simulation starts, which has no edge, with the clock
  // stopped. One block drives `ff`: Verilator mis-schedules a signal that two
  // blocks with different triggers drive.
  always begin
    if (rstbAsync === 1'b0) begin
      ff <= 3'b000;
      @(rstbAsync);
    end else begin
      @(posedge clk or negedge rstbAsync);
      if (rstbAsync === 1'b1)
        ff <= {ff[1:0], 1'b1};
    end
  end

  assign rstbSync = ff[2];
endmodule
