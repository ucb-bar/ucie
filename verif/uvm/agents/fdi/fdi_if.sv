// Flit-Aware Die-to-Die Interface. The Protocol Layer drives the lp_ pins,
// and the Adapter the pl_ pins. All pins are nets, so a design or an agent can
// drive either side.
interface fdi_if (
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

  // Adapter may forward words in the same clock in which the PHY delivers
  // them, and the PHY may gate that clock between words. The RDI interface has
  // the same port.
  wire phy_data_clock;
  wire data_up_source = phy_data_clock === 1'bz ? data_up_clock
                                                : phy_data_clock;

  wire lp_irdy;
  wire lp_valid;
  wire [DATA_BITS_MAX-1:0] lp_data;
  wire [7:0] lp_stream;
  wire lp_corrupt_crc;
  wire lp_dllp_valid;
  wire lp_retimer_crd;
  wire [3:0] lp_state_req;
  wire lp_linkerror;
  wire lp_rx_active_sts;
  wire lp_stallack;
  wire lp_clk_ack;
  wire lp_wake_req;
  wire lp_cfg_vld;
  wire lp_cfg_crd;
  wire [CONFIG_WIDTH_MAX-1:0] lp_cfg;

  wire pl_trdy;
  wire pl_valid;
  wire [DATA_BITS_MAX-1:0] pl_data;
  wire [7:0] pl_stream;
  wire pl_dllp_valid;
  wire pl_flit_cancel;
  wire pl_retimer_crd;
  wire [3:0] pl_state_sts;
  wire pl_inband_pres;
  wire pl_error;
  wire pl_cerror;
  wire pl_nferror;
  wire pl_trainerror;
  wire pl_phyinrecenter;
  wire pl_rx_active_req;
  wire [3:0] pl_protocol;
  wire [3:0] pl_protocol_flitfmt;
  wire pl_protocol_vld;
  wire pl_phyinl1;
  wire pl_phyinl2;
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
  wire [7:0] lp_stream_driven;
  wire lp_corrupt_crc_driven;
  wire lp_dllp_valid_driven;
  wire lp_stallack_driven;
  wire pl_trdy_driven;
  wire pl_valid_driven;
  wire [DATA_BITS_MAX-1:0] pl_data_driven;
  wire [7:0] pl_stream_driven;
  wire pl_dllp_valid_driven;
  wire pl_flit_cancel_driven;
  wire pl_error_driven;

  // Some Adapters have a combinational path from lp_rx_active_sts to the next
  // pl_rx_active_req
  wire pl_rx_active_req_driven;
  wire receiver_opens_at_once;

  assign pl_rx_active_req =
      receiver_opens_at_once === 1'b1 && !lp_rx_active_sts
          ? 1'b1 : pl_rx_active_req_driven;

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
  assign lp_stream =
      down_is_cleared && lp_stream_driven[0] !== 1'bz ? '0 : lp_stream_driven;
  assign lp_corrupt_crc =
      down_is_cleared && lp_corrupt_crc_driven !== 1'bz ? 1'b0
          : lp_corrupt_crc_driven;
  assign lp_dllp_valid =
      down_is_cleared && lp_dllp_valid_driven !== 1'bz ? 1'b0
          : lp_dllp_valid_driven;
  assign lp_stallack =
      down_is_cleared && lp_stallack_driven !== 1'bz ? 1'b0
          : lp_stallack_driven;
  assign pl_trdy =
      down_is_cleared && pl_trdy_driven !== 1'bz ? 1'b0 : pl_trdy_driven;
  assign pl_valid =
      up_is_cleared && pl_valid_driven !== 1'bz ? 1'b0 : pl_valid_driven;
  assign pl_data =
      up_is_cleared && pl_data_driven[0] !== 1'bz ? '0 : pl_data_driven;
  assign pl_stream =
      up_is_cleared && pl_stream_driven[0] !== 1'bz ? '0 : pl_stream_driven;
  assign pl_dllp_valid =
      up_is_cleared && pl_dllp_valid_driven !== 1'bz ? 1'b0
          : pl_dllp_valid_driven;
  assign pl_flit_cancel =
      up_is_cleared && pl_flit_cancel_driven !== 1'bz ? 1'b0
          : pl_flit_cancel_driven;
  assign pl_error =
      up_is_cleared && pl_error_driven !== 1'bz ? 1'b0 : pl_error_driven;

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
    pins.lp_stream = lp_stream;
    pins.lp_corrupt_crc = lp_corrupt_crc;
    pins.lp_dllp_valid = lp_dllp_valid;
    pins.lp_rx_active_sts = lp_rx_active_sts;
    pins.pl_stream = pl_stream;
    pins.pl_dllp_valid = pl_dllp_valid;
    pins.pl_flit_cancel = pl_flit_cancel;
    pins.pl_rx_active_req = pl_rx_active_req;
    pins.pl_protocol = pl_protocol;
    pins.pl_protocol_flitfmt = pl_protocol_flitfmt;
    pins.pl_protocol_vld = pl_protocol_vld;
    pins.pl_phyinl1 = pl_phyinl1;
    pins.pl_phyinl2 = pl_phyinl2;
  end

  clocking upper_cb @(posedge clock);
    default input #1step output #0;
    input reset, pins;
    output lp_retimer_crd, lp_state_req, lp_linkerror, lp_rx_active_sts,
           lp_clk_ack, lp_wake_req, lp_cfg_vld, lp_cfg_crd, lp_cfg;
  endclocking

  clocking upper_transmit_cb @(posedge data_down_clock);
    default input #1step output #0;
    input pins;
    output lp_irdy = lp_irdy_driven,
           lp_valid = lp_valid_driven,
           lp_data = lp_data_driven,
           lp_stream = lp_stream_driven,
           lp_corrupt_crc = lp_corrupt_crc_driven,
           lp_dllp_valid = lp_dllp_valid_driven,
           lp_stallack = lp_stallack_driven;
  endclocking

  clocking lower_cb @(posedge clock);
    default input #1step output #0;
    input reset, pins;
    output pl_retimer_crd, pl_state_sts, pl_inband_pres, pl_cerror, pl_nferror,
           pl_trainerror, pl_phyinrecenter, pl_phyinl1, pl_phyinl2,
           receiver_opens_at_once, pl_protocol, pl_protocol_flitfmt,
           pl_protocol_vld, pl_speedmode, pl_max_speedmode, pl_lnk_cfg,
           pl_clk_req, pl_wake_ack, pl_cfg_vld, pl_cfg_crd, pl_cfg;
    output pl_rx_active_req = pl_rx_active_req_driven;
  endclocking

  // On FDI pl_stallreq belongs to the control clock. On RDI it belongs to the
  // data clock.
  clocking lower_stall_cb @(posedge clock);
    default output #0;
    output pl_stallreq;
  endclocking

  clocking lower_transmit_cb @(posedge data_down_clock);
    default input #1step output #0;
    input pins;
    output pl_trdy = pl_trdy_driven;
  endclocking

  clocking lower_receive_cb @(posedge data_up_clock);
    default input #1step output #0;
    input pins;
    output pl_valid = pl_valid_driven,
           pl_data = pl_data_driven,
           pl_stream = pl_stream_driven,
           pl_dllp_valid = pl_dllp_valid_driven,
           pl_flit_cancel = pl_flit_cancel_driven,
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
