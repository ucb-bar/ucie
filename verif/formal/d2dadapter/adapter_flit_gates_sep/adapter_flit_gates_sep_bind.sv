// Checkers sample edges of the control clock, so a reset has to last for at
// least one, as the chip's reset does. A synchronizer of that clock releases
// it.
module adapter_flit_gates_reset_props (
  input logic clk,
  input logic rst,
  input logic chip_rst,
  input logic dom_rst
);

  logic started, clocked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) started <= 1'b0;
    else started <= 1'b1;
  end
  always_ff @(posedge clk or negedge dom_rst) begin
    if (!dom_rst) clocked <= 1'b0;
    else clocked <= 1'b1;
  end

  assume_adapter_mainband_start_in_reset: assume property (
      @(posedge clk) disable iff (rst) !started |-> chip_rst
  );

  assume_adapter_mainband_reset_clocked: assume property (
      @(negedge dom_rst) disable iff (rst) clocked
  );

endmodule

bind D2DAdapterView adapter_flit_gates_reset_props u_reset (.*);
