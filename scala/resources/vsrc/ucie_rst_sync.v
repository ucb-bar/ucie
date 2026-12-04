module ucie_rst_sync (
  input  clk,
  input  rstbAsync,
  output rstbSync
);
  reg [2:0] ff;

  always @(posedge clk or negedge rstbAsync) begin
    if (!rstbAsync)
      ff <= 3'b000;
    else
      ff <= {ff[1:0], 1'b1};
  end
  // The reset is a level, as in a flop. A reset already low when the
  // simulation starts has no edge for the block above, and the clock may be
  // stopped then. `wait` sees the level.
  always begin
    wait (rstbAsync === 1'b0);
    ff <= 3'b000;
    @(rstbAsync);
  end

  assign rstbSync = ff[2];
endmodule
