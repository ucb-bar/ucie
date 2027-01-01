// Package fields of Link Capability are HWInit. A strap or the local
// firmware sets them, never the remote, and MBINIT must advertise the same.
// Software sets a target below them in Link Control.

module link_capability_fv #(
  parameter logic [14:0] CAPABILITY_ADDRESS,

  // Register as the part was built
  parameter logic [31:0] BUILT_CAPABILITY,

  // Highest rate that the part can run at
  parameter logic [3:0] HIGHEST_RATE
) (
  input logic clk,
  input logic rst,

  // Software's reset of the Link, which does not reset the sticky fields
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
  input logic sb_remote,
  input logic sb_write,
  input logic sb_is_64,
  input logic [23:0] sb_address,
  input logic [7:0] sb_be,
  input logic [63:0] sb_data,
  input logic sb_resp_valid,
  input logic sb_resp_ready,
  input logic [31:0] sb_resp_data,

  // Target width as a Logical Lane Map code
  input logic [2:0] width_code,

  // Values sent in MBINIT.PARAM
  input logic [3:0] rate,
  input logic clock_phase
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;

  // Max Link Width and Speeds, APMW and SPMW. Each lies within one byte.
  localparam logic [31:0] FIRMWARE_FIELDS = 32'h0050_00fe;
  localparam logic [31:0] SPEED_FIELD = 32'h0000_00f0;
  localparam logic [31:0] WIDTH_FIELD = 32'h0000_000e;
  localparam logic [3:0] RATE_24G = 4'h4;

  // Number of Lanes of each Max Link Width code. 5h and 6h are reserved.
  function automatic int lane_count(input logic [2:0] code);
    case (code)
      3'h0: return 16;
      3'h1: return 32;
      3'h2: return 64;
      3'h3: return 128;
      3'h4: return 256;
      3'h7: return 8;
      default: return 0;
    endcase
  endfunction

  // Firmware cannot set more than the part has. A larger or reserved value
  // leaves the field unchanged.
  function automatic logic width_fits_part(input logic [2:0] code);
    return lane_count(code) != 0 &&
        lane_count(code) <= lane_count(BUILT_CAPABILITY[3:1]);
  endfunction
  function automatic logic [31:0] merged_write(
      input logic [31:0] previous_value, input logic [31:0] data,
      input logic [3:0] be);
    logic [31:0] bits;
    bits = {{8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}} & FIRMWARE_FIELDS;
    if (data[7:4] > HIGHEST_RATE) bits &= ~SPEED_FIELD;
    if (!width_fits_part(data[3:1])) bits &= ~WIDTH_FIELD;
    return previous_value & ~bits | data & bits;
  endfunction

  wire bus_accepted = a_valid && a_ready;
  wire capability_accessed = bus_accepted &&
      a_address[14:2] == CAPABILITY_ADDRESS[14:2];
  wire sideband_accepted = sb_valid && sb_ready;

  // It may also be the upper half of 64 bits
  wire sideband_low = sb_address == 24'(CAPABILITY_ADDRESS) && !sb_is_64;
  wire sideband_high = sb_address == 24'(CAPABILITY_ADDRESS - 15'h4) &&
      sb_is_64;
  wire sideband_writes = sideband_accepted && sb_write && (sideband_low ||
      sideband_high);
  wire [31:0] sideband_word = sideband_high ? sb_data[63:32] : sb_data[31:0];
  wire [3:0] sideband_word_be = sideband_high ? sb_be[7:4] : sb_be[3:0];

  // Last value that this die set
  logic [31:0] capability;
  always_ff @(posedge clk) begin
    if (rst) capability <= BUILT_CAPABILITY;
    else if (capability_accessed && a_opcode != GET) begin
      capability <= merged_write(capability, a_data, a_mask);
    end else if (sideband_writes && !sb_remote) begin
      capability <= merged_write(capability, sideband_word, sideband_word_be);
    end
  end

  // Sideband read returns the value at the time of the request
  logic read_pending;
  logic [31:0] expected_resp_data;
  always_ff @(posedge clk) begin
    if (rst) read_pending <= 1'b0;
    else if (sideband_accepted) begin
      read_pending <= !sb_write && sideband_low && sb_be[3:0] == '1;
      expected_resp_data <= capability;
    end else if (sb_resp_valid && sb_resp_ready) read_pending <= 1'b0;
  end

  //////////////////
  // Link Control //
  //////////////////
  // "Default is same as 'Max Link Width' field in UCIe Link Capability
  // register", and the same for the speed. The target therefore follows that
  // field until software writes it, and again after a reset of the Link, as the
  // target is not sticky.
  localparam logic [14:0] CONTROL_ADDRESS = CAPABILITY_ADDRESS + 15'h4;
  localparam logic [31:0] TARGET_WIDTH_FIELD = 32'h0000_003c;
  localparam logic [31:0] TARGET_SPEED_FIELD = 32'h0000_03c0;
  localparam logic [2:0] MAX_WIDTH_X8 = 3'h7;
  localparam logic [3:0] TARGET_WIDTH_X8 = 4'h1;

  // Logical Lane Map codes of a x16 module
  localparam logic [2:0] LOWER_8 = 3'b001, ALL_16 = 3'b011;

  // The two fields encode widths differently
  wire [3:0] max_width_as_target =
    capability[3:1] == MAX_WIDTH_X8 ?
        TARGET_WIDTH_X8 : 4'(capability[3:1]) + 4'h2;

  wire control_accessed = bus_accepted &&
      a_address[14:2] == CONTROL_ADDRESS[14:2];
  wire sideband_control_accessed = sideband_accepted &&
      sb_address == 24'(CONTROL_ADDRESS);
  wire sideband_control_writes = sideband_control_accessed && sb_write;
  wire control_writes = control_accessed && a_opcode != GET;
  wire [31:0] control_data = control_writes ? a_data : sb_data[31:0];
  wire [3:0] control_be = control_writes ? a_mask :
    sideband_control_writes ? sb_be[3:0] : '0;

  // Field spans two bytes, so a write may change one part of it
  wire [31:0] control_written_bits = {{8{control_be[3]}}, {8{control_be[2]}},
                              {8{control_be[1]}}, {8{control_be[0]}}};
  wire writes_width = (control_written_bits & TARGET_WIDTH_FIELD) != '0;
  wire writes_speed = (control_written_bits & TARGET_SPEED_FIELD) != '0;

  logic target_width_written, target_speed_written;
  logic [3:0] written_target_width, written_target_speed;
  wire [3:0] target_width = target_width_written ?
      written_target_width : max_width_as_target;
  wire [3:0] target_speed = target_speed_written ?
      written_target_speed : capability[7:4];
  wire [31:0] control = {22'h0, target_speed, target_width, 2'h0};
  wire [31:0] control_next = control & ~control_written_bits |
                             control_data & control_written_bits;
  always_ff @(posedge clk) begin
    if (rst || link_rst) begin
      {target_width_written, target_speed_written} <= '0;
    end else begin
      if (writes_width) begin
        target_width_written <= 1'b1;
        written_target_width <= control_next[5:2];
      end
      if (writes_speed) begin
        target_speed_written <= 1'b1;
        written_target_speed <= control_next[9:6];
      end
    end
  end

  logic control_read_pending;
  logic [3:0] expected_target_width, expected_target_speed;
  always_ff @(posedge clk) begin
    if (rst) control_read_pending <= 1'b0;
    else if (sideband_accepted) begin
      control_read_pending <= !sb_write && sideband_control_accessed &&
          sb_be[1:0] == '1;
      {expected_target_speed, expected_target_width} <= {target_speed,
          target_width};
    end else if (sb_resp_valid && sb_resp_ready) control_read_pending <= 1'b0;
  end

  ////////////////
  // Assertions //
  ////////////////
  assert_link_capability_bus_read_value: assert property (
      capability_accessed && a_opcode == GET |-> d_valid && d_data == capability
  );

  assert_link_capability_sideband_read_value: assert property (
      sb_resp_valid && read_pending |-> sb_resp_data == expected_resp_data
  );

  assert_link_capability_target_width: assert property (
      control_accessed && a_opcode == GET |->
        d_valid && d_data[5:2] == target_width
  );

  assert_link_capability_target_speed: assert property (
      control_accessed && a_opcode == GET |->
        d_valid && d_data[9:6] == target_speed
  );

  assert_link_capability_sideband_target_width: assert property (
      sb_resp_valid && control_read_pending |->
          sb_resp_data[5:2] == expected_target_width
  );

  assert_link_capability_sideband_target_speed: assert property (
      sb_resp_valid && control_read_pending |->
          sb_resp_data[9:6] == expected_target_speed
  );

  // PHY receives the lower of target and capability. A Target Link Width of
  // 0h is reserved, so the capability then applies.
  assert_link_capability_advertised_rate_within_target: assert property (rate ==
    (target_speed < capability[7:4] ? target_speed : capability[7:4]));
  wire is_x8 = capability[3:1] == MAX_WIDTH_X8 ||
      target_width == TARGET_WIDTH_X8;

  assert_link_capability_x8_uses_lower_lanes: assert property (
      is_x8 |-> width_code == LOWER_8
  );

  // Package that connects eight Lanes reports that in SPMW
  localparam int SPMW_BIT = 22;

  assert_link_capability_x16_uses_all_lanes: assert property (
      !is_x8 && !capability[SPMW_BIT] |-> width_code == ALL_16
  );

  // Only 24 and 32 GT/s have a quarter-rate clock to request
  assert_link_capability_quadrature_needs_high_rate: assert property (
      clock_phase |-> rate >= RATE_24G
  );

  ////////////
  // Covers //
  ////////////
  wire capability_changes = merged_write(capability, sideband_word,
      sideband_word_be) != capability;
  wire bus_reads = capability_accessed && a_opcode == GET;

  cover_link_capability_rate_lowered_by_firmware: cover property (
      capability[7:4] < BUILT_CAPABILITY[7:4] && rate == capability[7:4]
  );

  // Width that the part lacks, and a reserved one
  wire writes_unfit_width = capability_accessed && a_opcode != GET &&
      a_mask[0] && !width_fits_part(a_data[3:1]);

  cover_link_capability_width_beyond_part: cover property (
      writes_unfit_width && lane_count(a_data[3:1]) != 0 ##1 bus_reads
  );

  cover_link_capability_reserved_width: cover property (
      writes_unfit_width && lane_count(a_data[3:1]) == 0 ##1 bus_reads
  );

  // The rest of such a write still takes effect
  cover_link_capability_speed_written_with_unfit_width: cover property (
      writes_unfit_width && a_data[7:4] < capability[7:4] ##1
        bus_reads && capability[7:4] == $past(a_data[7:4])
  );

  cover_link_capability_width_beyond_part_over_sideband: cover property (
      sideband_writes && !sb_remote && sideband_word_be[0] &&
          !width_fits_part(sideband_word[3:1]) ##[1:4]
        bus_reads
  );

  cover_link_capability_remote_write: cover property (
      sideband_writes && sb_remote && sideband_low && capability_changes
          ##[1:4] bus_reads
  );

  cover_link_capability_remote_write_64: cover property (
      sideband_writes && sb_remote && sideband_high && capability_changes
          ##[1:4] bus_reads
  );

  cover_link_capability_local_write: cover property (
      sideband_writes && !sb_remote && capability_changes ##[1:4] bus_reads
  );

  cover_link_capability_sideband_read: cover property (
      sb_resp_valid && read_pending
  );

  cover_link_capability_quadrature_advertised: cover property (clock_phase);

  // Firmware lowers the rate or the width while software has set no target
  cover_link_capability_target_follows: cover property (
      control_accessed && a_opcode == GET && !target_speed_written &&
        capability[7:4] < BUILT_CAPABILITY[7:4] &&
            d_data[9:6] == capability[7:4]
  );

  cover_link_capability_target_follows_x8: cover property (
      !target_width_written && capability[3:1] == MAX_WIDTH_X8 &&
          width_code == LOWER_8
  );

  cover_link_capability_target_sideband: cover property (
      sb_resp_valid && control_read_pending && !target_speed_written &&
        expected_target_speed < BUILT_CAPABILITY[7:4]
  );

  cover_link_capability_target_written: cover property (
      target_speed_written && target_width_written &&
          target_speed < capability[7:4] &&
        target_width == TARGET_WIDTH_X8 && rate == target_speed &&
        width_code == LOWER_8
  );
  for (genvar x8 = 0; x8 < 2; x8++) begin : g_none
    cover_link_capability_no_target_width: cover property (
        target_width_written && target_width == '0 &&
            width_code == (x8 ? LOWER_8 : ALL_16)
    );
  end

  cover_link_capability_x8_part_overrides_target: cover property (
      target_width_written && target_width == 4'h2 && width_code == LOWER_8
  );

  // Half of the speed is written, over the bus and over the sideband
  wire writes_half_speed = $onehot(control_be[1:0]) &&
              control_next[9:6] != target_speed;

  cover_link_capability_half_speed: cover property (
      control_writes && writes_half_speed
          ##1 control_accessed && a_opcode == GET
  );

  cover_link_capability_half_speed_sideband: cover property (
      sideband_control_writes && !control_writes && writes_half_speed ##1
        control_accessed && a_opcode == GET
  );

  // Reset clears software's target but keeps firmware's setting
  cover_link_capability_target_after_link_reset: cover property (
      target_speed_written && target_speed < capability[7:4] ##1 link_rst ##[1:4]
        !link_rst && !target_speed_written &&
            capability[7:4] < BUILT_CAPABILITY[7:4] &&
        rate == capability[7:4]
  );

  cover_link_capability_target_after_reset: cover property (
      @(posedge clk) disable iff (0)
      !rst && target_speed_written && target_speed < capability[7:4] ##1 rst
          ##[1:4]
        !rst && !target_speed_written && rate == capability[7:4]
  );

  // Quarter-rate request ends when the rate is lowered
  cover_link_capability_quadrature_ends_with_rate: cover property (
      clock_phase ##1 !clock_phase && rate < RATE_24G
  );

endmodule

bind D2DAdapterRegsView link_capability_fv #(
  .CAPABILITY_ADDRESS(15'(verif_cfg_pkg::LINK_CAPABILITY_BASE)),
  .BUILT_CAPABILITY(32'(verif_cfg_pkg::LINK_CAPABILITY)),
  .HIGHEST_RATE(4'(verif_cfg_pkg::HIGHEST_SPEED))
) u_link_capability (
  .clk, .rst(dom_rst), .link_rst(ctrl_linkReset),
  .a_valid(bus_a_valid), .a_ready(bus_a_ready), .a_opcode(bus_a_bits_opcode),
  .a_address(bus_a_bits_address), .a_mask(bus_a_bits_mask),
  .a_data(bus_a_bits_data), .d_valid(bus_d_valid), .d_data(bus_d_bits_data),
  .sb_valid(dut.io_regs_sidebandRegTarget_req_valid),
  .sb_ready(dut.io_regs_sidebandRegTarget_req_ready),
  .sb_remote(dut.io_regs_sidebandRegTarget_req_bits_remote),
  .sb_write(dut.io_regs_sidebandRegTarget_req_bits_write),
  .sb_is_64(dut.io_regs_sidebandRegTarget_req_bits_is64),
  .sb_address(dut.io_regs_sidebandRegTarget_req_bits_logicalOffset),
  .sb_be(dut.io_regs_sidebandRegTarget_req_bits_be),
  .sb_data(dut.io_regs_sidebandRegTarget_req_bits_wdata),
  .sb_resp_valid(dut.io_regs_sidebandRegTarget_resp_valid),
  .sb_resp_ready(dut.io_regs_sidebandRegTarget_resp_ready),
  .sb_resp_data(dut.io_regs_sidebandRegTarget_resp_bits_rdata[31:0]),
  .width_code(phy_ctrl_targetWidthCode),
  .rate(phy_ctrl_localPhyParamSettings_bits_maxDataRate),
  .clock_phase(phy_ctrl_localPhyParamSettings_bits_clockPhase));
