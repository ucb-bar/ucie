// Training Setup 1 to 4 of Module 0 configure the data-to-clock tests. The PHY
// must get their fields, and reads must return them.

module training_setup_fv #(
  // Address of Training Setup 1. The others follow at 10h, 20h and 40h from it.
  parameter logic [14:0] SETUP_ADDRESS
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

  input logic [2:0] data_pattern,
  input logic [2:0] valid_pattern,
  input logic [3:0] clock_phase,
  input logic burst_mode,
  input logic [15:0] burst_count,
  input logic [15:0] idle_count,
  input logic [15:0] iterations,
  input logic [15:0] lane_mask,
  input logic [15:0] lane_threshold,
  input logic [15:0] total_threshold
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Lane mask has 64 bits, so two words
  typedef enum logic [2:0] {
    TEST_SETUP, COUNTS, MASK_LOW, MASK_HIGH, THRESHOLDS
  } word_e;
  localparam int WORD_COUNT = 5;
  localparam logic [WORD_COUNT-1:0][14:0] WORD_OFFSET =
    {15'h40, 15'h24, 15'h20, 15'h10, 15'h0};

  // The other halves of the remaining words belong to the next module
  localparam logic [WORD_COUNT-1:0] HAS_UPPER_WORD = 5'b01100;

  // Burst Count, Idle Count and Iterations start at 4h, all else at 0
  localparam logic [WORD_COUNT-1:0][31:0] DEFAULTS =
    {32'h0, 32'h0, 32'h0, 32'h0004_0004, 32'h0000_2000};
  localparam logic [WORD_COUNT-1:0][31:0] DEFINED_BITS =
    {32'hffff_ffff, 32'hffff_ffff, 32'hffff_ffff, 32'hffff_ffff,
     32'h07ff_ffff};

  logic [WORD_COUNT-1:0][31:0] value, bits, to;
  for (genvar w = 0; w < WORD_COUNT; w++) begin : g_word
    always_ff @(posedge clk) begin
      if (rst || link_rst) value[w] <= DEFAULTS[w];
      else value[w] <= value[w] & ~bits[w] | to[w] & bits[w];
    end
    register_word_fv u_word (
      .at(SETUP_ADDRESS + WORD_OFFSET[w]), .paired(HAS_UPPER_WORD[w]),
      .care(DEFINED_BITS[w]), .value(value[w]), .bits(bits[w]), .to(to[w]),
      .clk, .rst, .a_valid, .a_ready, .a_opcode, .a_address, .a_mask, .a_data,
      .d_valid, .d_data, .sb_valid, .sb_ready, .sb_write, .sb_is_64,
      .sb_address, .sb_be, .sb_data, .sb_resp_valid, .sb_resp_ready,
      .sb_resp_data, .sb_resp_unsupported);
  end

  // Reserved codes are not checked
  localparam logic [2:0] LAST_DEFINED_PATTERN = 3'd1;
  localparam logic [3:0] LAST_DEFINED_PHASE = 4'd2;

  assert_training_setup_data_pattern: assert property (
      value[TEST_SETUP][2:0] <= LAST_DEFINED_PATTERN |->
          data_pattern == value[TEST_SETUP][2:0]
  );

  assert_training_setup_valid_pattern: assert property (
      value[TEST_SETUP][5:3] == '0 |-> valid_pattern == '0
  );

  assert_training_setup_clock_phase: assert property (
      value[TEST_SETUP][9:6] <= LAST_DEFINED_PHASE |->
          clock_phase == value[TEST_SETUP][9:6]
  );

  assert_training_setup_burst_mode: assert property (
      burst_mode == value[TEST_SETUP][10]
  );

  assert_training_setup_burst_count: assert property (
      burst_count == value[TEST_SETUP][26:11]
  );

  assert_training_setup_idle_count: assert property (
      idle_count == value[COUNTS][15:0]
  );

  assert_training_setup_iterations: assert property (
      iterations == value[COUNTS][31:16]
  );

  // Module has 16 Lanes, and no redundant ones
  assert_training_setup_lane_mask: assert property (
      lane_mask == value[MASK_LOW][15:0]
  );

  assert_training_setup_lane_threshold: assert property (
      lane_threshold == 16'(value[THRESHOLDS][15:4])
  );

  // Every test compares per Lane (assert_adapter_regs_compares_by_lane), so
  // only the per-Lane threshold applies, and the aggregate one in bits 31:16 is
  // unused
  assert_training_setup_total_threshold: assert property (
      total_threshold == lane_threshold
  );

  cover_training_setup_all_fields_at_maximum: cover property (
      data_pattern == LAST_DEFINED_PATTERN && clock_phase == LAST_DEFINED_PHASE &&
          burst_mode &&
        burst_count == '1 && idle_count == '1 && iterations == '1 &&
        lane_mask == '1 && lane_threshold == 16'h0fff
  );

  cover_training_setup_defaults_after_link_reset: cover property (
      value != DEFAULTS ##1 link_rst ##1 value == DEFAULTS
  );

endmodule

bind D2DAdapterRegsView training_setup_fv #(
  .SETUP_ADDRESS(15'(verif_cfg_pkg::PHY_CAPABILITY_BASE + 32'h10))
) u_training_setup (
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
  .data_pattern(phy_ctrl_linkTrainingParameters_dataPattern),
  .valid_pattern(phy_ctrl_linkTrainingParameters_validPattern),
  .clock_phase(phy_ctrl_linkTrainingParameters_clockPhase),
  .burst_mode(phy_ctrl_linkTrainingParameters_patternMode),
  .burst_count(phy_ctrl_linkTrainingParameters_burstCount),
  .idle_count(phy_ctrl_linkTrainingParameters_idleCount),
  .iterations(phy_ctrl_linkTrainingParameters_iterationCount),
  .lane_mask(phy_ctrl_rxCompareLaneMask),
  .lane_threshold(phy_ctrl_maxErrorThresholdPerLane),
  .total_threshold(phy_ctrl_linkTrainingParameters_maxErrorThreshold));
