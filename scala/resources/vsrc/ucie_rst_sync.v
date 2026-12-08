module ucie_rst_sync (
  input  clk,
  input  rstbAsync,
  output rstbSync
);
  // Three flops with an asynchronous reset. The initial value is for
  // simulation: a reset already low at time zero has no edge, and with the
  // clock stopped nothing else would clear the flops. Synthesis ignores it.
  reg [2:0] ff = 3'b000;

  always @(posedge clk or negedge rstbAsync) begin
    if (!rstbAsync)
      ff <= 3'b000;
    else
      ff <= {ff[1:0], 1'b1};
  end

  assign rstbSync = ff[2];
endmodule
