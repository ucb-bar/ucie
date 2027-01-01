// Current Lane Map register of module 0 shows the Rx Lanes that the PHY
// found operational, until the next training.

module lane_map_fv #(
  // Address of the lower word
  parameter logic [14:0] BASE_ADDRESS
) (
  input logic clk,
  input logic rst,

  // Software's reset of the registers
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

  // PHY's final Lane map
  input logic settled,
  input logic [15:0] lanes
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;
  wire bus_accepted = a_valid && a_ready;
  wire sb_aligned = sb_address[1:0] == '0 && !(sb_is_64 && sb_address[2]);
  wire sb_writes = sb_valid && sb_ready && sb_write && sb_aligned;

  for (genvar w = 0; w < 2; w++) begin : g_word
    localparam logic [12:0] WORD_INDEX = BASE_ADDRESS[14:2] + 13'(w);
    wire bus_writes = bus_accepted && a_opcode != GET &&
        a_address[14:2] == WORD_INDEX;
    wire sideband_writes_low = sb_writes && sb_address[23:2] == 22'(WORD_INDEX);
    wire sideband_writes_high = sb_writes && sb_is_64 &&
                sb_address[23:2] + 22'd1 == 22'(WORD_INDEX);
    wire [3:0] write_be = bus_writes ? a_mask : sideband_writes_low ?
        sb_be[3:0] : sideband_writes_high ? sb_be[7:4] : '0;
    wire [31:0] write_data = bus_writes ? a_data : sideband_writes_high ?
        sb_data[63:32] : sb_data[31:0];

    // "bits 63:16 of this register are not applicable" on Standard Package
    wire [31:0] found_lanes = w == 0 ? 32'(lanes) : '0;

    // Register is RW and "Default Value is all 0s". The PHY's result takes
    // priority over a write in the same cycle.
    logic [31:0] lane_map;
    always_ff @(posedge clk) begin
      if (rst || link_rst) lane_map <= '0;
      else if (settled) begin
        lane_map <= found_lanes;
      end else begin
        for (int b = 0; b < 4; b++) begin
          if (write_be[b]) lane_map[8 * b +: 8] <= write_data[8 * b +: 8];
        end
      end
    end

    wire bus_reads = bus_accepted && a_opcode == GET &&
        a_address[14:2] == WORD_INDEX;

    assert_lane_map_reads_value: assert property (
        bus_reads |-> d_valid && d_data == lane_map
    );

    cover_lane_map_byte_written: cover property (
        write_be == 4'b0010 && write_data[15:8] != lane_map[15:8] && !settled &&
            !link_rst
        ##1 bus_reads && lane_map != '0
    );

    cover_lane_map_write_and_phy_result_together: cover property (
        write_be != '0 && write_data != found_lanes && settled && !link_rst
            ##1 bus_reads
    );
  end

  // Fewer Lanes after another training
  cover_lane_map_fewer_lanes_after_retraining: cover property (
      settled && lanes == 16'hFFFF ##[1:4] settled && lanes == 16'h00FF
      ##1 g_word[0].bus_reads && d_data == 32'h00FF
  );

endmodule

bind D2DAdapterRegsView lane_map_fv #(
  .BASE_ADDRESS(15'(verif_cfg_pkg::LINK_TEST_BASE - 32'h1100 + 32'h1060))
) u_lane_map (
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
  .settled(phy_status_rxLaneMapCommit), .lanes(phy_status_rxLaneMask));
