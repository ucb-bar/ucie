// PHY and Adapter timer registers behind the whole register block. Word and
// byte writes over the bus and the sideband must give the same value. Reset
// values depend on the build and are checked in phy_timer_regs.

module timer_registers_fv #(
  // Address of the first of the four
  parameter logic [14:0] BASE_ADDRESS,
  localparam int TIMER_COUNT = 4, localparam int TIMER_BYTES = 3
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
  input logic sb_write,
  input logic sb_is_64,
  input logic [23:0] sb_address,
  input logic [7:0] sb_be,
  input logic [63:0] sb_data,

  // Values that the timers use
  input logic [TIMER_COUNT-1:0][8*TIMER_BYTES-1:0] timers
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;
  wire bus_accepted = a_valid && a_ready;
  wire sb_aligned = sb_address[1:0] == '0 && !(sb_is_64 && sb_address[2]);
  wire sb_writes = sb_valid && sb_ready && sb_write && sb_aligned;

  for (genvar i = 0; i < TIMER_COUNT; i++) begin : g_timer
    localparam logic [12:0] WORD_INDEX = BASE_ADDRESS[14:2] + 13'(i);
    wire bus_writes = bus_accepted && a_opcode != GET &&
        a_address[14:2] == WORD_INDEX;
    wire sideband_writes_low = sb_writes && sb_address[23:2] == 22'(WORD_INDEX);
    wire sideband_writes_high = sb_writes && sb_is_64 &&
                sb_address[23:2] + 22'd1 == 22'(WORD_INDEX);
    wire [3:0] write_be = bus_writes ? a_mask : sideband_writes_low ?
        sb_be[3:0] : sideband_writes_high ? sb_be[7:4] : '0;
    wire [31:0] write_data = bus_writes ? a_data : sideband_writes_high ?
        sb_data[63:32] : sb_data[31:0];

    for (genvar b = 0; b < TIMER_BYTES; b++) begin : g_byte
      wire [7:0] timer_byte = timers[i][8 * b +: 8];
      wire [7:0] written_byte = write_data[8 * b +: 8];

      assert_timer_register_byte_holds_last_write: assert property (
          ##1 timer_byte == ($past(write_be[b]) ?
              $past(written_byte) : $past(timer_byte))
      );

      // Only this byte changes, over the bus and over the sideband
      wire changes_this_byte_only = write_be == 4'(1 << b) &&
          written_byte != timer_byte;

      cover_timer_register_byte_written_over_bus: cover property (
          bus_writes && changes_this_byte_only
              ##1 timer_byte == $past(written_byte)
      );

      cover_timer_register_byte_written_over_sideband: cover property (
          !bus_writes && changes_this_byte_only
              ##1 timer_byte == $past(written_byte)
      );
    end

    assert_timer_register_reads_value: assert property (
        bus_accepted && a_opcode == GET && a_address[14:2] == WORD_INDEX |->
          d_valid && d_data == 32'(timers[i])
    );

    // No timer byte is enabled while the bus carries another value
    cover_timer_register_write_without_enabled_byte: cover property (
        bus_writes && a_mask[TIMER_BYTES-1:0] == '0 &&
            a_data[8*TIMER_BYTES-1:0] != timers[i]
    );
  end

endmodule

bind D2DAdapterRegsView timer_registers_fv #(
  // Timers precede the faults and the part's capabilities
  .BASE_ADDRESS(15'(verif_cfg_pkg::PART_CAPABILITY_BASE - 32'h18))
) u_timers (
  .clk, .rst(dom_rst),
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
  .timers({dut.io_regs_timeoutCycles, phy_ctrl_timers_linkErrorMin,
    phy_ctrl_timers_resetMin, phy_ctrl_timers_handshakeTimeout}));
