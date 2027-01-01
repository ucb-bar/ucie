// PHY Capability register is read-only for software and the remote.
// Firmware, or the Protocol Layer over FDI, describes the part in
// PART_CAPABILITY, which the remote can only read, and PHY Capability reports
// the same.

module phy_capability_fv #(
  parameter logic [14:0] CAPABILITY_ADDRESS,
  parameter logic [14:0] PART_ADDRESS,

  // PHY Capability as the part was built
  parameter logic [31:0] BUILT_CAPABILITY
) (
  input logic clk,
  input logic rst,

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
  input logic sb_resp_unsupported,

  // Field that the PHY uses
  input logic [4:0] tx_vswing
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;

  // Terminated Link, Tx equalization, Tx Vswing, Rx Clock Mode and Phase, and
  // TARR belong to the part. The package type and Tightly Coupled Mode are
  // fixed by the build, and the rest is reserved.
  localparam logic [31:0] PART_FIELDS = 32'h0002_7bf8;
  localparam logic [31:0] BUILD_FIELDS = 32'h0001_8000;

  wire bus_accepted = a_valid && a_ready;
  wire part_addressed = a_address[14:2] == PART_ADDRESS[14:2];
  wire capability_addressed = a_address[14:2] == CAPABILITY_ADDRESS[14:2];

  // Write changes only the enabled bytes, so it may change half of Tx Vswing
  wire [31:0] bus_written_bits = {{8{a_mask[3]}}, {8{a_mask[2]}},
                        {8{a_mask[1]}}, {8{a_mask[0]}}} & PART_FIELDS;

  // Protocol Layer write behaves the same. The upper half of the aligned 64
  // bits has no register, so a write that enables one of its bytes is refused,
  // and an aborted request must not change this register.
  wire sideband_accepted = sb_valid && sb_ready;
  wire sideband_part_addressed = sb_address == 24'(PART_ADDRESS);
  wire [31:0] sideband_written_bits = {{8{sb_be[3]}}, {8{sb_be[2]}},
                         {8{sb_be[1]}}, {8{sb_be[0]}}} & PART_FIELDS;
  wire sideband_write_refused = sb_is_64 && sb_be[7:4] != '0;
  wire local_write = sideband_accepted && !sb_remote && sb_write &&
      sideband_part_addressed &&
    !sideband_write_refused;

  // Last description by this die
  logic [31:0] part;
  always_ff @(posedge clk) begin
    if (rst) part <= BUILT_CAPABILITY & PART_FIELDS;
    else if (bus_accepted && a_opcode != GET && part_addressed) begin
      part <= part & ~bus_written_bits | a_data & bus_written_bits;
    end else if (local_write) begin
      part <=
      part & ~sideband_written_bits | sb_data[31:0] & sideband_written_bits;
    end
  end
  wire [31:0] capability = part | BUILT_CAPABILITY & BUILD_FIELDS;

  // Sideband read returns the value at the time of the request
  wire sideband_read_accepted = sideband_accepted && !sb_write && !sb_is_64 &&
      sb_be[3:0] == '1;
  logic capability_read_pending, part_read_pending;
  logic [31:0] expected_resp_data;

  // Whether the write of the pending response was refused
  logic part_write_pending, pending_refused;
  always_ff @(posedge clk) begin
    if (rst) begin
      capability_read_pending <= 1'b0;
      part_read_pending <= 1'b0;
      part_write_pending <= 1'b0;
    end else if (sideband_accepted) begin
      capability_read_pending <= sideband_read_accepted &&
          sb_address == 24'(CAPABILITY_ADDRESS);
      part_read_pending <= sideband_read_accepted && sideband_part_addressed;
      expected_resp_data <= sideband_part_addressed ? part : capability;
      part_write_pending <= sb_write && sideband_part_addressed;
      pending_refused <= sideband_write_refused;
    end else if (sb_resp_valid && sb_resp_ready) begin
      capability_read_pending <= 1'b0;
      part_read_pending <= 1'b0;
      part_write_pending <= 1'b0;
    end
  end

  ////////////////
  // Assertions //
  ////////////////
  // Earlier writes must not change the capability that software reads
  assert_phy_capability_reads_part_abilities: assert property (
      bus_accepted && a_opcode == GET && capability_addressed |->
        d_valid && d_data == capability
  );

  assert_phy_capability_part_register_reads_last_write: assert property (
      bus_accepted && a_opcode == GET && part_addressed |->
          d_valid && d_data == part
  );

  // Remote and the Protocol Layer read the same
  assert_phy_capability_sideband_read_value: assert property (
      sb_resp_valid && (capability_read_pending || part_read_pending) |->
        sb_resp_data == expected_resp_data
  );

  // Response of a write reports a refusal
  assert_phy_capability_write_refusal_reported: assert property (
      sb_resp_valid && part_write_pending |->
          sb_resp_unsupported == pending_refused
  );

  // PHY advertises the described Vswing to the remote
  assert_phy_capability_vswing_from_part: assert property (
      tx_vswing == part[9:5]
  );

  ////////////
  // Covers //
  ////////////
  wire remote_writes_part = sideband_accepted && sb_remote && sb_write &&
      sb_be[0] &&
    sideband_part_addressed && (sb_data[7:0] & PART_FIELDS[7:0]) != part[7:0];

  cover_phy_capability_part_changed: cover property (
      part != (BUILT_CAPABILITY & PART_FIELDS)
  );

  cover_phy_capability_write_ignored: cover property (
      bus_accepted && a_opcode != GET && capability_addressed && a_mask == '1 &&
        a_data[17:3] == '1 ##1
      bus_accepted && a_opcode == GET && capability_addressed
  );

  cover_phy_capability_write_refused: cover property (
      sb_resp_valid && part_write_pending && pending_refused
  );

  cover_phy_capability_remote_write_ignored: cover property (
      remote_writes_part
          ##[1:4] bus_accepted && a_opcode == GET && part_addressed
  );

  cover_phy_capability_protocol_layer_write: cover property (
      local_write && sb_be[0] && (sb_data[7:0] & PART_FIELDS[7:0]) != part[7:0]
        ##[1:4] bus_accepted && a_opcode == GET && part_addressed
  );

  cover_phy_capability_half_of_vswing_written: cover property (
      bus_accepted && a_opcode != GET && part_addressed && a_mask[1:0] == 2'b10 &&
        a_data[9:8] != part[9:8] ##1
      bus_accepted && a_opcode == GET && part_addressed &&
          tx_vswing[4:3] != $past(tx_vswing[4:3])
        && tx_vswing[2:0] == $past(tx_vswing[2:0]) && tx_vswing[2:0] != '0
  );

  cover_phy_capability_sideband_capability: cover property (
      sb_resp_valid && capability_read_pending
  );

  cover_phy_capability_sideband_part: cover property (
      sb_resp_valid && part_read_pending
  );

endmodule

bind D2DAdapterRegsView phy_capability_fv #(
  .CAPABILITY_ADDRESS(15'(verif_cfg_pkg::PHY_CAPABILITY_BASE)),
  .PART_ADDRESS(15'(verif_cfg_pkg::PART_CAPABILITY_BASE)),
  .BUILT_CAPABILITY(32'(verif_cfg_pkg::PHY_CAPABILITY))
) u_capability (
  .clk, .rst(dom_rst),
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
  .sb_resp_unsupported(dut.io_regs_sidebandRegTarget_resp_bits_unsupported),
  .tx_vswing(phy_ctrl_localPhyParamSettings_bits_voltageSwing));
