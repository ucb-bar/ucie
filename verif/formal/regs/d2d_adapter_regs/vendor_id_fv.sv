// Vendor ID in the headers of both vendor blocks. Only the local die can
// write it, over the bus or as the Protocol Layer over FDI.

module vendor_id_fv #(
  parameter logic [14:0] VENDOR_ID,
  parameter logic [14:0] PHY_VENDOR_HEADER,
  parameter logic [14:0] ADAPTER_VENDOR_HEADER,

  // Value at build time
  parameter logic [15:0] BUILT_VENDOR_ID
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
  input logic [63:0] sb_resp_data,
  input logic sb_resp_unsupported
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;

  // Register Block Identifiers
  localparam logic [15:0] ADAPTER_BLOCK_ID = 16'h2, PHY_BLOCK_ID = 16'h3;

  wire bus_writes = a_valid && a_ready && a_opcode != GET &&
                    a_address[14:2] == VENDOR_ID[14:2];
  wire remote_access_accepted = sb_valid && sb_ready && sb_remote &&
      !bus_writes;

  logic [31:0] bits, to;
  logic [15:0] vendor_id;
  wire [15:0] set_bits = remote_access_accepted ? '0 : bits[15:0];
  always_ff @(posedge clk) begin
    if (rst) vendor_id <= BUILT_VENDOR_ID;
    else vendor_id <= vendor_id & ~set_bits | to[15:0] & set_bits;
  end

  // The other half of the aligned 64 bits has no register
  register_word_fv u_own (
    .at(VENDOR_ID), .paired(1'b0), .care('1), .value({16'h0, vendor_id}),
    .clk, .rst, .a_valid, .a_ready, .a_opcode, .a_address, .a_mask, .a_data,
    .d_valid, .d_data, .sb_valid, .sb_ready, .sb_write, .sb_is_64,
    .sb_address, .sb_be, .sb_data, .sb_resp_valid, .sb_resp_ready,
    .sb_resp_data, .sb_resp_unsupported, .bits, .to);
  register_word_fv u_phy_header (
    .at(PHY_VENDOR_HEADER), .paired(1'b1), .care('1),
        .value({PHY_BLOCK_ID, vendor_id}),
    .bits(), .to(),
    .clk, .rst, .a_valid, .a_ready, .a_opcode, .a_address, .a_mask, .a_data,
    .d_valid, .d_data, .sb_valid, .sb_ready, .sb_write, .sb_is_64,
    .sb_address, .sb_be, .sb_data, .sb_resp_valid, .sb_resp_ready,
    .sb_resp_data, .sb_resp_unsupported);
  register_word_fv u_adapter_header (
    .at(ADAPTER_VENDOR_HEADER), .paired(1'b1), .care('1),
    .value({ADAPTER_BLOCK_ID, vendor_id}), .bits(), .to(),
    .clk, .rst, .a_valid, .a_ready, .a_opcode, .a_address, .a_mask, .a_data,
    .d_valid, .d_data, .sb_valid, .sb_ready, .sb_write, .sb_is_64,
    .sb_address, .sb_be, .sb_data, .sb_resp_valid, .sb_resp_ready,
    .sb_resp_data, .sb_resp_unsupported);

  wire adapter_header_read = a_valid && a_ready && a_opcode == GET &&
                       a_address[14:2] == ADAPTER_VENDOR_HEADER[14:2];

  cover_vendor_id_change_shows_in_header: cover property (
      bus_writes && a_mask == 4'h3 && a_data[15:0] != BUILT_VENDOR_ID ##[1:3]
        adapter_header_read && vendor_id != BUILT_VENDOR_ID
  );

  cover_vendor_id_one_byte_written: cover property (
      bus_writes && a_mask == 4'h2 && a_data[15:8] != vendor_id[15:8]
  );

  cover_vendor_id_written_by_protocol_layer: cover property (
      !remote_access_accepted && !bus_writes && set_bits == '1 &&
          to[15:0] != vendor_id
  );

  // Remote write is ignored
  cover_vendor_id_remote_write_ignored: cover property (
      remote_access_accepted && bits[15:0] == '1 && to[15:0] != vendor_id
          ##[1:3] adapter_header_read
  );

endmodule

bind D2DAdapterRegsView vendor_id_fv #(
  .VENDOR_ID(15'(verif_cfg_pkg::VENDOR_ID_BASE)),
  .PHY_VENDOR_HEADER(15'(verif_cfg_pkg::PHY_VENDOR_BASE)),
  .ADAPTER_VENDOR_HEADER(15'(verif_cfg_pkg::ADAPTER_VENDOR_BASE)),
  .BUILT_VENDOR_ID(16'(verif_cfg_pkg::VENDOR_ID))
) u_vendor_id (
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
  .sb_resp_data(dut.io_regs_sidebandRegTarget_resp_bits_rdata),
  .sb_resp_unsupported(dut.io_regs_sidebandRegTarget_resp_bits_unsupported));
