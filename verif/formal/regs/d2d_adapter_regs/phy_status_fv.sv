// Physical Layer Status register must report the local setup, the remote's
// advertisement and the negotiated parameters.

module phy_status_fv
  import spec_ltsm_pkg::*;
#(
  parameter logic [14:0] STATUS_ADDRESS
) (
  input logic clk,
  input logic rst,
  input logic link_rst,
  input logic controller_rst,

  // Register bus
  input logic a_valid,
  input logic a_ready,
  input logic [2:0] a_opcode,
  input logic [14:0] a_address,
  input logic d_valid,
  input logic [31:0] d_data,

  // Controls of the PHY
  input logic rx_terminated,
  input logic tx_eq,

  // Status of the PHY. The settings hold between exchanges, and valid marks
  // them as those of the current Link.
  input logic [3:0] lt_state,
  input logic settings_valid,
  input logic clock_mode,
  input logic remote_clock_phase,
  input logic tarr,
  input logic lanes_reversed
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;
  localparam int RX_TERMINATED_BIT = 3, TX_EQ_BIT = 4, CLOCK_MODE_BIT = 5,
      CLOCK_PHASE_BIT = 6,
    LANES_REVERSED_BIT = 7, TARR_BIT = 18;

  wire bus_reads = a_valid && a_ready && a_opcode == GET &&
               a_address[14:2] == STATUS_ADDRESS[14:2];

  // Last advertisement of the remote is kept after its Link ends. A reset
  // of the registers restores the default.
  logic clock_mode_q, clock_phase_q;
  always_ff @(posedge clk) begin
    if (rst || link_rst) {clock_mode_q, clock_phase_q} <= '0;
    else if (settings_valid) begin
      {clock_mode_q, clock_phase_q} <= {clock_mode, remote_clock_phase};
    end
  end

  // New value may take a cycle to appear
  wire advertisement_settled =
    !settings_valid ||
        {clock_mode, remote_clock_phase} == {clock_mode_q, clock_phase_q};

  // TARR is operational from negotiation until the end of that Link
  wire tarr_operational = settings_valid && tarr &&
                     !(lt_state inside {LT_RESET, LT_TRAINERROR});
  wire tarr_gone = !settings_valid || !tarr || lt_state == LT_TRAINERROR;

  assert_phy_status_reports_local_setup: assert property (
      bus_reads |-> d_valid && d_data[RX_TERMINATED_BIT] == rx_terminated &&
                d_data[TX_EQ_BIT] == tx_eq &&
                    d_data[LANES_REVERSED_BIT] == lanes_reversed
  );

  assert_phy_status_reports_remote_advertisement: assert property (
      bus_reads && advertisement_settled |->
        d_data[CLOCK_MODE_BIT] == clock_mode_q &&
            d_data[CLOCK_PHASE_BIT] == clock_phase_q
  );

  assert_phy_status_tarr_shown_while_operational: assert property (
      bus_reads && tarr_operational |-> d_data[TARR_BIT]
  );

  assert_phy_status_tarr_low_without_link: assert property (
      bus_reads && tarr_gone |-> !d_data[TARR_BIT]
  );

  // Bits 17 to 8 are corrections for rates above 32 GT/s only, and the other
  // bits are reserved
  assert_phy_status_unused_bits_zero: assert property (
      bus_reads |->
          d_data[31:19] == '0 && d_data[17:8] == '0 && d_data[2:0] == '0
  );

  cover_phy_status_advertisement_kept_without_link: cover property (
      bus_reads && advertisement_settled && !settings_valid && clock_mode_q &&
          clock_phase_q
  );

  cover_phy_status_advertisement_kept_over_reset: cover property (
      settings_valid && clock_mode && remote_clock_phase ##1 controller_rst ##1
      !controller_rst && !settings_valid && bus_reads && d_data[CLOCK_MODE_BIT] &&
      d_data[CLOCK_PHASE_BIT]
  );

  cover_phy_status_tarr_lost: cover property (
      bus_reads && tarr_operational ##[1:$] bus_reads && tarr_gone && tarr
  );

endmodule

bind D2DAdapterRegsView phy_status_fv #(
  .STATUS_ADDRESS(15'(verif_cfg_pkg::LINK_TEST_BASE - 32'h1100 + 32'h1008))
) u_phy_status (
  .clk, .rst(dom_rst), .link_rst(ctrl_linkReset), .controller_rst,
  .a_valid(bus_a_valid), .a_ready(bus_a_ready), .a_opcode(bus_a_bits_opcode),
  .a_address(bus_a_bits_address), .d_valid(bus_d_valid),
  .d_data(bus_d_bits_data),
  .rx_terminated(phy_ctrl_rxTermEnable), .tx_eq(phy_ctrl_txEqEnable),
  .lt_state(phy_status_ltState),
  .settings_valid(phy_status_negotiatedPhyParamSettings_valid),
  .clock_mode(phy_status_negotiatedPhyParamSettings_bits_clockMode),
  .remote_clock_phase(phy_status_remoteClockPhase),
  .tarr(phy_status_negotiatedPhyParamSettings_bits_txAdjRuntime),
  .lanes_reversed(phy_status_doLaneReversal));
