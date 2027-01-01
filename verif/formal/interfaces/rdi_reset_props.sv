// Every RDI signal is 0 coming out of reset, data included. The two sides may
// leave reset at different times, and neither may start the other by accident.

module rdi_reset_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1,
  parameter int W = 512,
  parameter int NC = 32,

  // Side without clock gating may tie its clock or wake request to 1
  parameter bit WAKE_MAY_BE_TIED = 1'b0,
  parameter bit CLOCK_MAY_BE_TIED = 1'b0,
  parameter bit ONE_CLOCK = 1'b1
) (
  input logic clk,
  input logic rst,

  // Receive data has a clock of its own, the same one where RDI has one
  input logic tx_clk,
  input logic tx_rst,
  input logic rx_clk,
  input logic rx_rst,
  input logic lp_irdy,
  input logic lp_valid,
  input logic [W-1:0] lp_data,
  input logic [3:0] lp_state_req,
  input logic lp_linkerror,
  input logic lp_stallack,
  input logic lp_clk_ack,
  input logic lp_wake_req,
  input logic lp_cfg_vld,
  input logic [NC-1:0] lp_cfg,
  input logic lp_cfg_crd,
  input logic pl_trdy,
  input logic pl_valid,
  input logic [W-1:0] pl_data,
  input logic pl_error,
  input logic [3:0] pl_state_sts,
  input logic pl_inband_pres,
  input logic pl_cerror,
  input logic pl_nferror,
  input logic pl_trainerror,
  input logic pl_phyinrecenter,
  input logic pl_stallreq,
  input logic [2:0] pl_speedmode,
  input logic pl_max_speedmode,
  input logic [2:0] pl_lnk_cfg,
  input logic pl_clk_req,
  input logic pl_wake_ack,
  input logic pl_cfg_vld,
  input logic [NC-1:0] pl_cfg,
  input logic pl_cfg_crd
);

  logic rst_q, tx_rst_q, rx_rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) tx_rst_q <= 1'b1;
    else tx_rst_q <= 1'b0;
  end
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) rx_rst_q <= 1'b1;
    else rx_rst_q <= 1'b0;
  end

  // With free-running clocks nothing is known before the first edge, so only
  // the end of a reset is checked there
  wire from_rst = rst_q && !rst ||
    ONE_CLOCK && $past(rst, 1, 1'b1, @(posedge clk));
  wire from_tx_rst = tx_rst_q && !tx_rst ||
    ONE_CLOCK && $past(tx_rst, 1, 1'b1, @(posedge tx_clk));
  wire from_rx_rst = rx_rst_q && !rx_rst ||
    ONE_CLOCK && $past(rx_rst, 1, 1'b1, @(posedge rx_clk));

  // Adapter's side
  property p_lp_transmit;
    @(posedge tx_clk) from_tx_rst |->
      !lp_irdy && !lp_valid && lp_data == '0;
  endproperty
  property p_lp_control;
    @(posedge clk) from_rst |->
      lp_state_req == '0 && !lp_linkerror && !lp_clk_ack && !lp_stallack;
  endproperty
  property p_lp_wake;
    @(posedge clk) from_rst |-> !lp_wake_req || WAKE_MAY_BE_TIED;
  endproperty
  property p_lp_sideband;
    @(posedge clk) from_rst |->
      !lp_cfg_vld && lp_cfg == '0 && !lp_cfg_crd;
  endproperty

  // Physical Layer's side
  property p_pl_transmit;
    @(posedge tx_clk) from_tx_rst |-> !pl_trdy && !pl_stallreq;
  endproperty
  property p_pl_receive;
    @(posedge rx_clk) from_rx_rst |->
      !pl_valid && pl_data == '0 && !pl_error;
  endproperty
  property p_pl_control;
    @(posedge clk) from_rst |->
      pl_state_sts == '0 && !pl_inband_pres && !pl_cerror && !pl_nferror &&
      !pl_trainerror && !pl_phyinrecenter && pl_speedmode == '0 &&
      !pl_max_speedmode && pl_lnk_cfg == '0 && !pl_wake_ack;
  endproperty
  property p_pl_clock;
    @(posedge clk) from_rst |-> !pl_clk_req || CLOCK_MAY_BE_TIED;
  endproperty
  property p_pl_sideband;
    @(posedge clk) from_rst |->
      !pl_cfg_vld && pl_cfg == '0 && !pl_cfg_crd;
  endproperty

  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_rdi_reset_lp_transmit: assert property (p_lp_transmit);

    assert_rdi_reset_lp_control: assert property (p_lp_control);

    assert_rdi_reset_lp_wake: assert property (p_lp_wake);

    assert_rdi_reset_lp_sideband: assert property (p_lp_sideband);

    assume_rdi_reset_pl_transmit: assume property (p_pl_transmit);

    assume_rdi_reset_pl_receive: assume property (p_pl_receive);

    assume_rdi_reset_pl_control: assume property (p_pl_control);

    assume_rdi_reset_pl_clock: assume property (p_pl_clock);

    assume_rdi_reset_pl_sideband: assume property (p_pl_sideband);
  end else begin : g_phy
    assume_rdi_reset_lp_transmit: assume property (p_lp_transmit);

    assume_rdi_reset_lp_control: assume property (p_lp_control);

    assume_rdi_reset_lp_wake: assume property (p_lp_wake);

    assume_rdi_reset_lp_sideband: assume property (p_lp_sideband);

    assert_rdi_reset_pl_transmit: assert property (p_pl_transmit);

    assert_rdi_reset_pl_receive: assert property (p_pl_receive);

    assert_rdi_reset_pl_control: assert property (p_pl_control);

    assert_rdi_reset_pl_clock: assert property (p_pl_clock);

    assert_rdi_reset_pl_sideband: assert property (p_pl_sideband);
  end

  // Reset while the Link is up
  cover_rdi_reset_reset_in_active: cover property (@(posedge clk)
    pl_state_sts == 4'b0001 ##1 rst ##[1:$] !rst);

endmodule
