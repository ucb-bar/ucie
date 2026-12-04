// Stand-in for the forwarded-clock RX tile until its cell is delivered: the RX
// data tile (`RX_EDIT_DCC`) with a tap on its front end's output, ahead of the
// deserializer, leaving through a gate as `clkout`. Every other pin is the
// data tile's, under the same name, and does the same: the lane deserializes
// what arrives on its bump on whatever clock reaches `CLK_IN_RX`.
//
// Needs RX_EDIT_DCC.v and dcc.v in the compile list.
module rx_clock_lane (
   input D2D_RX,
   input CLK_IN_RX,
   input RESET,
   output CLK16,
   output [15:0] O_ST5,
   output [15:0] E_ST5,
   input [31:0] Dctrl,
   input [5:0] RES_ON,
   input [7:0] VREF,
   input [82:0] en_n,
   input [78:0] en_p_b,
   input [1:0] cap_sel,
   input [1:0] cap_sel_b,
   input sense_en,
   input sense_en_b,
   input [6:0] rdac_code,
   input cmp_swap,
   input cmp_swap_b,
   input cmp_clk,
   output cmp_q,
   output clkout,
   input clk_gate_en
);
  RX_EDIT_DCC lane (
    .D2D_RX(D2D_RX),
    .CLK_IN_RX(CLK_IN_RX),
    .RESET(RESET),
    .CLK16(CLK16),
    .O_ST5(O_ST5),
    .E_ST5(E_ST5),
    .Dctrl(Dctrl),
    .RES_ON(RES_ON),
    .VREF(VREF),
    .en_n(en_n),
    .en_p_b(en_p_b),
    .cap_sel(cap_sel),
    .cap_sel_b(cap_sel_b),
    .sense_en(sense_en),
    .sense_en_b(sense_en_b),
    .rdac_code(rdac_code),
    .cmp_swap(cmp_swap),
    .cmp_swap_b(cmp_swap_b),
    .cmp_clk(cmp_clk),
    .cmp_q(cmp_q)
  );

  // The tap: the front end's output, which here is the bump itself, as the
  // data tile's model has its front end change no logic value.
  wire clkout_raw = D2D_RX;

  // Active-high enable for the tapped clock leaving this lane. Low stops the
  // clock reaching the distribution tree, so while the tree takes this clock
  // none of the RX lanes are clocked.
  //
  // The enable is asynchronous to this clock. As in the TX gate
  // (`global_delayline_gate`), three flops on the clock synchronize it, and
  // a clock gate cell (a latch open while the clock is low, then an AND)
  // driven by the third flop gates the clock. A change takes effect on the
  // fourth rising edge after it, and only while the clock runs. Every path
  // fits in a whole period. A shut gate holds the clock low.
  reg [2:0] en_sync = 3'b0;
  always @(posedge clkout_raw) en_sync <= {en_sync[1:0], clk_gate_en};
  reg gate_en_latched = 1'b0;
  always @(*) begin
    if (!clkout_raw) gate_en_latched = en_sync[2];
  end
  assign clkout = clkout_raw & gate_en_latched;
endmodule
