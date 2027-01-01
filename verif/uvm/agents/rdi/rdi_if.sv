// Raw Die-to-Die Interface. The Adapter drives the lp_ pins, and the PHY
// the pl_ pins. All pins are nets, so a design or an agent can drive either
// side.
interface rdi_if (
  input logic clock,
  input logic reset,
  input wire transmit_clock,
  input wire receive_clock
);
  timeunit 1ns;
  timeprecision 1ps;

  import layer_types_pkg::*;

  // Spec has one clock. A design with separate clocks for the data
  // directions connects them here. Unconnected clocks follow the control clock.
  wire data_down_clock = transmit_clock === 1'bz ? clock : transmit_clock;
  wire data_up_clock = receive_clock === 1'bz ? clock : receive_clock;

  // PHY that gates its receive clock between words delivers them with a clock
  // that keeps running. A testbench with such a PHY connects that clock here.
  wire phy_data_clock;
  wire data_up_source = phy_data_clock === 1'bz ? data_up_clock
                                                : phy_data_clock;

  wire lp_irdy;
  wire lp_valid;
  wire [DATA_BITS_MAX-1:0] lp_data;
  wire lp_retimer_crd;
  wire [3:0] lp_state_req;
  wire lp_linkerror;
  wire lp_stallack;
  wire lp_clk_ack;
  wire lp_wake_req;
  wire lp_cfg_vld;
  wire lp_cfg_crd;
  wire [CONFIG_WIDTH_MAX-1:0] lp_cfg;

  wire pl_trdy;
  wire pl_valid;
  wire [DATA_BITS_MAX-1:0] pl_data;
  wire pl_retimer_crd;
  wire [3:0] pl_state_sts;
  wire pl_inband_pres;
  wire pl_error;
  wire pl_cerror;
  wire pl_nferror;
  wire pl_trainerror;
  wire pl_phyinrecenter;
  wire pl_stallreq;
  wire [2:0] pl_speedmode;
  wire pl_max_speedmode;
  wire [2:0] pl_lnk_cfg;
  wire pl_clk_req;
  wire pl_wake_ack;
  wire pl_cfg_vld;
  wire pl_cfg_crd;
  wire [CONFIG_WIDTH_MAX-1:0] pl_cfg;

  // Data pins that the agents drive. A reset may be shorter than a period
  // of the data clocks, but it clears the flops of a design at once.
  wire lp_irdy_driven;
  wire lp_valid_driven;
  wire [DATA_BITS_MAX-1:0] lp_data_driven;
  wire lp_stallack_driven;
  wire pl_trdy_driven;
  wire pl_stallreq_driven;
  wire pl_valid_driven;
  wire [DATA_BITS_MAX-1:0] pl_data_driven;
  wire pl_error_driven;

  // Control pins that the PHY's agent drives. They follow a reset one clock
  // later, unless the testbench has a PHY whose flops the same reset clears
  bit phy_shares_reset = 0;
  wire [3:0] pl_state_sts_driven;
  wire pl_retimer_crd_driven;
  wire pl_inband_pres_driven;
  wire pl_cerror_driven;
  wire pl_nferror_driven;
  wire pl_trainerror_driven;
  wire pl_phyinrecenter_driven;
  wire pl_clk_req_driven;
  wire pl_wake_ack_driven;
  wire pl_cfg_vld_driven;
  wire pl_cfg_crd_driven;
  logic control_is_cleared = 1;

  always @(posedge reset or posedge clock)
    control_is_cleared <= reset && phy_shares_reset;

  // Set until the first edge of the data clock after reset
  logic down_is_cleared = 1;
  logic up_is_cleared = 1;

  always @(posedge reset or posedge data_down_clock) down_is_cleared <= reset;
  always @(posedge reset or posedge data_up_source) up_is_cleared <= reset;

  assign lp_irdy =
      down_is_cleared && lp_irdy_driven !== 1'bz ? 1'b0 : lp_irdy_driven;
  assign lp_valid =
      down_is_cleared && lp_valid_driven !== 1'bz ? 1'b0 : lp_valid_driven;
  assign lp_data =
      down_is_cleared && lp_data_driven[0] !== 1'bz ? '0 : lp_data_driven;
  assign lp_stallack =
      down_is_cleared && lp_stallack_driven !== 1'bz ? 1'b0
          : lp_stallack_driven;
  assign pl_trdy =
      down_is_cleared && pl_trdy_driven !== 1'bz ? 1'b0 : pl_trdy_driven;
  assign pl_stallreq =
      down_is_cleared && pl_stallreq_driven !== 1'bz ? 1'b0
          : pl_stallreq_driven;
  assign pl_valid =
      up_is_cleared && pl_valid_driven !== 1'bz ? 1'b0 : pl_valid_driven;
  assign pl_data =
      up_is_cleared && pl_data_driven[0] !== 1'bz ? '0 : pl_data_driven;
  assign pl_error =
      up_is_cleared && pl_error_driven !== 1'bz ? 1'b0 : pl_error_driven;

  assign pl_state_sts =
      control_is_cleared && pl_state_sts_driven[0] !== 1'bz ? StatusReset
          : pl_state_sts_driven;
  assign pl_retimer_crd =
      control_is_cleared && pl_retimer_crd_driven !== 1'bz ? 1'b0
          : pl_retimer_crd_driven;
  assign pl_inband_pres =
      control_is_cleared && pl_inband_pres_driven !== 1'bz ? 1'b0
          : pl_inband_pres_driven;
  assign pl_cerror =
      control_is_cleared && pl_cerror_driven !== 1'bz ? 1'b0 : pl_cerror_driven;
  assign pl_nferror =
      control_is_cleared && pl_nferror_driven !== 1'bz ? 1'b0
          : pl_nferror_driven;
  assign pl_trainerror =
      control_is_cleared && pl_trainerror_driven !== 1'bz ? 1'b0
          : pl_trainerror_driven;
  assign pl_phyinrecenter =
      control_is_cleared && pl_phyinrecenter_driven !== 1'bz ? 1'b0
          : pl_phyinrecenter_driven;
  assign pl_clk_req =
      control_is_cleared && pl_clk_req_driven !== 1'bz ? 1'b0
          : pl_clk_req_driven;
  assign pl_wake_ack =
      control_is_cleared && pl_wake_ack_driven !== 1'bz ? 1'b0
          : pl_wake_ack_driven;
  assign pl_cfg_vld =
      control_is_cleared && pl_cfg_vld_driven !== 1'bz ? 1'b0
          : pl_cfg_vld_driven;
  assign pl_cfg_crd =
      control_is_cleared && pl_cfg_crd_driven !== 1'bz ? 1'b0
          : pl_cfg_crd_driven;

  layer_pins_s pins;

  always_comb begin
    pins = '0;
    pins.lp_irdy = lp_irdy;
    pins.lp_valid = lp_valid;
    pins.lp_retimer_crd = lp_retimer_crd;
    pins.lp_state_req = lp_state_req;
    pins.lp_linkerror = lp_linkerror;
    pins.lp_stallack = lp_stallack;
    pins.lp_clk_ack = lp_clk_ack;
    pins.lp_wake_req = lp_wake_req;
    pins.lp_cfg_vld = lp_cfg_vld;
    pins.lp_cfg_crd = lp_cfg_crd;
    pins.lp_cfg = lp_cfg;
    pins.pl_trdy = pl_trdy;
    pins.pl_valid = pl_valid;
    pins.pl_retimer_crd = pl_retimer_crd;
    pins.pl_state_sts = pl_state_sts;
    pins.pl_inband_pres = pl_inband_pres;
    pins.pl_error = pl_error;
    pins.pl_cerror = pl_cerror;
    pins.pl_nferror = pl_nferror;
    pins.pl_trainerror = pl_trainerror;
    pins.pl_phyinrecenter = pl_phyinrecenter;
    pins.pl_stallreq = pl_stallreq;
    pins.pl_speedmode = pl_speedmode;
    pins.pl_max_speedmode = pl_max_speedmode;
    pins.pl_lnk_cfg = pl_lnk_cfg;
    pins.pl_clk_req = pl_clk_req;
    pins.pl_wake_ack = pl_wake_ack;
    pins.pl_cfg_vld = pl_cfg_vld;
    pins.pl_cfg_crd = pl_cfg_crd;
    pins.pl_cfg = pl_cfg;
  end

  clocking upper_cb @(posedge clock);
    default input #1step output #0;
    input reset, pins;
    output lp_retimer_crd, lp_state_req, lp_linkerror, lp_clk_ack, lp_wake_req,
           lp_cfg_vld, lp_cfg_crd, lp_cfg;
  endclocking

  clocking upper_transmit_cb @(posedge data_down_clock);
    default input #1step output #0;
    input pins;
    output lp_irdy = lp_irdy_driven,
           lp_valid = lp_valid_driven,
           lp_data = lp_data_driven,
           lp_stallack = lp_stallack_driven;
  endclocking

  clocking lower_cb @(posedge clock);
    default input #1step output #0;
    input reset, pins;
    output pl_speedmode, pl_max_speedmode, pl_lnk_cfg, pl_cfg,
           pl_state_sts = pl_state_sts_driven,
           pl_retimer_crd = pl_retimer_crd_driven,
           pl_inband_pres = pl_inband_pres_driven,
           pl_cerror = pl_cerror_driven,
           pl_nferror = pl_nferror_driven,
           pl_trainerror = pl_trainerror_driven,
           pl_phyinrecenter = pl_phyinrecenter_driven,
           pl_clk_req = pl_clk_req_driven,
           pl_wake_ack = pl_wake_ack_driven,
           pl_cfg_vld = pl_cfg_vld_driven,
           pl_cfg_crd = pl_cfg_crd_driven;
  endclocking

  // PHY stops the data with pl_stallreq, so the pin belongs to the data
  // clock
  clocking lower_stall_cb @(posedge data_down_clock);
    default output #0;
    output pl_stallreq = pl_stallreq_driven;
  endclocking

  clocking lower_transmit_cb @(posedge data_down_clock);
    default input #1step output #0;
    input pins;
    output pl_trdy = pl_trdy_driven;
  endclocking

  clocking lower_receive_cb @(posedge data_up_source);
    default input #1step output #0;
    input pins;
    output pl_valid = pl_valid_driven,
           pl_data = pl_data_driven,
           pl_error = pl_error_driven;
  endclocking

  clocking monitor_cb @(posedge clock);
    default input #1step;
    input reset, pins, lp_data, pl_data;
  endclocking

  clocking monitor_transmit_cb @(posedge data_down_clock);
    default input #1step;
    input reset, down_is_cleared, pins, lp_data;
  endclocking

  clocking monitor_receive_cb @(posedge data_up_clock);
    default input #1step;
    input reset, up_is_cleared, pins, pl_data;
  endclocking
endinterface
