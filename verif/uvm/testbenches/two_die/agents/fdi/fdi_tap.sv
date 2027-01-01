// Bound into each Adapter. While an agent requests a state, its request
// replaces the Protocol Layer's.
module fdi_tap (
  input logic       clock,
  input logic       reset,
  input logic [3:0] state_req,
  input logic [3:0] state_sts,
  input logic       stall_req,
  input logic       stall_ack,
  input logic       rx_clock,
  input logic       pl_error
);
  fdi_if pins (.*);

  always @(pins.asking)
    if (pins.asking) force D2DAdapter.io_fdi_lpStateReq = pins.wanted;
    else release D2DAdapter.io_fdi_lpStateReq;
endmodule

bind D2DAdapter fdi_tap u_fdi (
  .clock     (clock),
  .reset     (reset),
  .state_req (io_fdi_lpStateReq),
  .state_sts (io_fdi_plStateSts),
  .stall_req (io_fdi_plStallReq),
  .stall_ack (io_fdi_lpStallAck),
  .rx_clock  (io_clkRst_rxDivClk),
  .pl_error  (io_fdi_plError)
);
