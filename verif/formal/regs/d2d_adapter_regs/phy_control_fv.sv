// PHY Control settings go to MBINIT.PARAM or to the PHY's circuits, limited to
// what the part can do. Rx termination follows the part until software writes
// it.

module phy_control_fv #(
  parameter logic [14:0] CONTROL_ADDRESS
) (
  input logic clk,
  input logic rst,

  // Software's reset of the Link, which keeps only sticky fields
  input logic link_rst,

  // Register bus
  input logic a_valid,
  input logic a_ready,
  input logic [2:0] a_opcode,
  input logic [14:0] a_address,
  input logic [3:0] a_mask,
  input logic [31:0] a_data,
  input logic d_valid,
  input logic [31:0] d_data,

  // Accesses over the sideband, of the remote or of the Protocol Layer
  input logic sb_valid,
  input logic sb_ready,
  input logic sb_write,
  input logic sb_is_64,
  input logic [23:0] sb_address,
  input logic [7:0] sb_be,
  input logic [63:0] sb_data,
  input logic sb_resp_valid,
  input logic sb_resp_ready,
  input logic [63:0] sb_resp_data,
  input logic sb_resp_unsupported,

  // Capabilities of the part as this die last described them, in the
  // layouts of PHY Capability and Link Capability. Their own checkers verify
  // both.
  input logic [31:0] part,
  input logic [31:0] link,

  // What is sent in MBINIT.PARAM
  input logic [3:0] rate,
  input logic clock_mode,
  input logic clock_phase,
  input logic x8,
  input logic tarr,

  // To the PHY's own circuits
  input logic rx_terminated,
  input logic tx_eq
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Fields of PHY Control
  localparam int RX_TERM_BIT = 3, TX_EQ_BIT = 4, CLOCK_MODE_BIT = 5,
      CLOCK_PHASE_BIT = 6, FORCE_X8_BIT = 8,
    TARR_BIT = 21;

  // Bits 2:0 may be of either kind, bit 7 is for Advanced Package, and the rest
  // is reserved
  localparam logic [31:0] DEFINED_BITS = 32'h003f_ff78;

  // Fields of PHY Capability and of Link Capability
  localparam int PART_RX_TERM_BIT = 3, PART_TX_EQ_BIT = 4,
      PART_CLOCK_MODES_LSB = 11, PART_CLOCK_PHASES_LSB = 13,
    PART_TARR_BIT = 17;
  localparam logic [1:0] ANY_CLOCK_MODE = 2'b00, FREE_RUNNING_ONLY = 2'b10;
  localparam logic [1:0] QUADRATURE_ONLY = 2'b01, QUADRATURE_ALSO = 2'b10;
  localparam int SPMW_BIT = 22;
  localparam logic [3:0] RATE_24G = 4'h4;

  wire [1:0] part_clock_modes = part[PART_CLOCK_MODES_LSB +: 2],
      part_clock_phases = part[PART_CLOCK_PHASES_LSB +: 2];

  logic [31:0] bits, to, written_value, written_since_reset;
  logic [31:0] care, value;
  always_ff @(posedge clk) begin
    if (rst || link_rst) begin
      {written_value, written_since_reset} <= '0;
    end else begin
      written_value <= written_value & ~bits | to & bits;
      written_since_reset <= written_since_reset | bits;
    end
  end

  // "Default is same as 'Terminated Link' bit in PHY capability register",
  // which firmware may still change. For a part without Strobe Mode "the bit is
  // set to 1", whatever software wrote. The other codes are reserved.
  always_comb begin
    care = DEFINED_BITS;
    value = written_value;
    if (!written_since_reset[RX_TERM_BIT]) begin
      value[RX_TERM_BIT] = part[PART_RX_TERM_BIT];
    end
    if (part_clock_modes == FREE_RUNNING_ONLY) value[CLOCK_MODE_BIT] = 1'b1;
    else if (part_clock_modes != ANY_CLOCK_MODE) care[CLOCK_MODE_BIT] = 1'b0;
  end
  register_word_fv u_word (.at(CONTROL_ADDRESS), .paired(1'b1),
    .clk, .rst, .a_valid, .a_ready, .a_opcode, .a_address, .a_mask, .a_data,
    .d_valid, .d_data, .sb_valid, .sb_ready, .sb_write, .sb_is_64,
    .sb_address, .sb_be, .sb_data, .sb_resp_valid, .sb_resp_ready,
    .sb_resp_data, .sb_resp_unsupported, .care, .value, .bits, .to);

  // "This bit is sent as the 'Clock Mode' bit"
  assert_phy_control_advertised_clock_mode: assert property (
      care[CLOCK_MODE_BIT] |-> clock_mode == value[CLOCK_MODE_BIT]
  );

  // Phase "should only be set to 1 if the operation at 24 GT/s or 32 GT/s
  // is supported and the receiver requires quarter-rate clocking", so the part
  // and the advertised rate both limit it
  assert_phy_control_advertised_clock_phase: assert property (
      clock_phase == (value[CLOCK_PHASE_BIT] && rate >= RATE_24G &&
        part_clock_phases inside {QUADRATURE_ONLY, QUADRATURE_ALSO})
  );

  assert_phy_control_x8_forced_by_software: assert property (
      x8 == (value[FORCE_X8_BIT] || link[SPMW_BIT])
  );

  assert_phy_control_tarr_advertised: assert property (
      tarr == (value[TARR_BIT] && part[PART_TARR_BIT])
  );

  // "Rx Termination disabled". While enabled, the running rate decides, which
  // link_termination checks.
  assert_phy_control_termination_off_when_disabled: assert property (
      !value[RX_TERM_BIT] |-> !rx_terminated
  );

  assert_phy_control_tx_eq_enabled: assert property (
      tx_eq == (value[TX_EQ_BIT] && part[PART_TX_EQ_BIT])
  );

  cover_phy_control_written_clock_mode_used: cover property (
      written_since_reset[CLOCK_MODE_BIT] && clock_mode &&
          part_clock_modes == ANY_CLOCK_MODE
  );

  cover_phy_control_clock_mode_forced_by_part: cover property (
      written_since_reset[CLOCK_MODE_BIT] && !written_value[CLOCK_MODE_BIT] &&
          clock_mode && part_clock_modes == FREE_RUNNING_ONLY
  );

  // Software's setting is kept over a firmware change until a Link reset
  cover_phy_control_written_termination_kept: cover property (
      written_since_reset[RX_TERM_BIT] &&
          value[RX_TERM_BIT] == part[PART_RX_TERM_BIT] ##1
        u_word.bus_reads && written_since_reset[RX_TERM_BIT] &&
            value[RX_TERM_BIT] != part[PART_RX_TERM_BIT]
  );

  cover_phy_control_termination_default_after_link_reset: cover property (
      written_since_reset[RX_TERM_BIT] &&
          value[RX_TERM_BIT] != part[PART_RX_TERM_BIT] ##1 link_rst ##[1:4]
        u_word.bus_reads && value[RX_TERM_BIT] == part[PART_RX_TERM_BIT] &&
            !link_rst
  );

  cover_phy_control_quadrature_advertised: cover property (clock_phase);

  cover_phy_control_quadrature_not_advertised: cover property (
      value[CLOCK_PHASE_BIT] && !clock_phase
  );

  cover_phy_control_x8_forced_by_software: cover property (
      x8 && !link[SPMW_BIT]
  );

  cover_phy_control_x8_from_package: cover property (
      x8 && !value[FORCE_X8_BIT]
  );

  cover_phy_control_tarr_advertised: cover property (tarr);

  cover_phy_control_termination_turned_off: cover property (
      rx_terminated ##1 !rx_terminated
  );

  cover_phy_control_tx_eq_enabled: cover property (tx_eq);

endmodule

bind D2DAdapterRegsView phy_control_fv #(
  .CONTROL_ADDRESS(15'(verif_cfg_pkg::PHY_CAPABILITY_BASE + 32'h4))
) u_phy_control (
  .clk, .rst(dom_rst), .link_rst(ctrl_linkReset),
  .a_valid(bus_a_valid), .a_ready(bus_a_ready), .a_opcode(bus_a_bits_opcode),
  .a_address(bus_a_bits_address), .a_mask(bus_a_bits_mask),
  .a_data(bus_a_bits_data), .d_valid(bus_d_valid), .d_data(bus_d_bits_data),
  .sb_valid(dut.io_regs_sidebandRegTarget_req_valid),
  .sb_ready(dut.io_regs_sidebandRegTarget_req_ready),
  .sb_write(dut.io_regs_sidebandRegTarget_req_bits_write),
  .sb_is_64(dut.io_regs_sidebandRegTarget_req_bits_is64),
  .sb_address(dut.io_regs_sidebandRegTarget_req_bits_logicalOffset),
  .sb_be(dut.io_regs_sidebandRegTarget_req_bits_be),
  .sb_data(dut.io_regs_sidebandRegTarget_req_bits_wdata),
  .sb_resp_valid(dut.io_regs_sidebandRegTarget_resp_valid),
  .sb_resp_ready(dut.io_regs_sidebandRegTarget_resp_ready),
  .sb_resp_data(dut.io_regs_sidebandRegTarget_resp_bits_rdata),
  .sb_resp_unsupported(dut.io_regs_sidebandRegTarget_resp_bits_unsupported),
  .part(u_capability.part), .link(u_link_capability.capability),
  .rate(phy_ctrl_localPhyParamSettings_bits_maxDataRate),
  .clock_mode(phy_ctrl_localPhyParamSettings_bits_clockMode),
  .clock_phase(phy_ctrl_localPhyParamSettings_bits_clockPhase),
  .x8(phy_ctrl_localPhyParamSettings_bits_ucieSx8),
  .tarr(phy_ctrl_localPhyParamSettings_bits_txAdjRuntime),
  .rx_terminated(phy_ctrl_rxTermEnable), .tx_eq(phy_ctrl_txEqEnable));
