// The four interrupts of the register block. Each is a level that is asserted
// while a status bit that software can read and its enable are both set.

module interrupts_fv #(
  // Event enables follow Link Status
  parameter logic [14:0] LINK_STATUS_ADDRESS,
  parameter logic [14:0] LINK_NOTIFY_ADDRESS,
  parameter logic [14:0] TRAIN_MODE_ADDRESS,
  parameter logic [14:0] TRAIN_STATUS_ADDRESS,
  parameter logic [14:0] PL_ERROR_STATUS_ADDRESS,
  parameter logic [14:0] PL_ERROR_MASK_ADDRESS
) (
  input logic clk,
  input logic rst,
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

  input logic link_event,
  input logic link_error,
  input logic training,
  input logic pl_error
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;

  wire bus_accepted = a_valid && a_ready;
  wire sideband_writes = sb_valid && sb_ready && sb_write;

  // Enable registers and their reset values
  localparam int NOTIFY_ENABLE = 0, MODE_ENABLE = 1, MASK_ENABLE = 2;
  localparam logic [2:0][14:0] ENABLE_ADDRESS = {PL_ERROR_MASK_ADDRESS,
      TRAIN_MODE_ADDRESS, LINK_NOTIFY_ADDRESS};
  localparam logic [2:0][31:0] ENABLE_BITS =
    {32'h0000_0001, 32'h0000_0004, 32'h002a_0003};
  localparam logic [2:0][31:0] ENABLE_DEFAULTS = {32'h1, 32'h0, 32'h0};

  // Policy bits are sticky over a link reset, while the spec's enables are
  // not
  localparam logic [2:0] STICKY = 3'b110;

  // Parity status follows the mask in a build with flit formats. Without
  // it a 64-bit write of the mask's upper half is refused.
`ifdef HAS_FLIT_FORMATS
  localparam logic [2:0] HAS_NO_UPPER_WORD = 3'b000;
`else
  localparam logic [2:0] HAS_NO_UPPER_WORD = 3'b100;
`endif

  function automatic logic [31:0] merged_write(
      input logic [31:0] previous_value, input logic [31:0] data,
      input logic [3:0] be, input logic [31:0] bits);
    bits &= {{8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
    return previous_value & ~bits | data & bits;
  endfunction

  // Last written enables. All three registers are lower halves, as their
  // addresses are multiples of 8.
  logic [31:0] enable[3];
  for (genvar i = 0; i < 3; i++) begin : g_enable
    wire write_refused = HAS_NO_UPPER_WORD[i] && sb_is_64 && sb_be[7:4] != '0;
    always_ff @(posedge clk) begin
      if (rst || link_rst && !STICKY[i]) enable[i] <= ENABLE_DEFAULTS[i];
      else if (bus_accepted && a_opcode != GET &&
          a_address[14:2] == ENABLE_ADDRESS[i][14:2]) begin
        enable[i] <= merged_write(enable[i], a_data, a_mask, ENABLE_BITS[i]);
      end else if (sideband_writes && sb_address == 24'(ENABLE_ADDRESS[i]) &&
          !write_refused) begin
        enable[i] <= merged_write(enable[i], sb_data[31:0], sb_be[3:0],
            ENABLE_BITS[i]);
      end
    end

    assert_interrupt_enable_reads_last_write: assert property (
        bus_accepted && a_opcode == GET &&
            a_address[14:2] == ENABLE_ADDRESS[i][14:2] |->
          d_valid && (d_data & ENABLE_BITS[i]) == enable[i]
    );
  end

  // Status comes from a read, as software reads it
  function automatic logic bus_reads_word(input logic [14:0] address);
    return bus_accepted && a_opcode == GET && a_address[14:2] == address[14:2];
  endfunction

  // Link Status changed, and Link width or speed changed
  wire [1:0] enabled_events = d_data[18:17] & enable[NOTIFY_ENABLE][1:0];

  // Correctable, non-fatal and fatal errors. The enables of the protocol's own
  // error reporting are located between theirs.
  wire [2:0] enabled_errors = d_data[21:19] &
    {enable[NOTIFY_ENABLE][21], enable[NOTIFY_ENABLE][19],
        enable[NOTIFY_ENABLE][17]};

  // Results not yet read
  wire results_pending = d_data[9:6] != '0;

`ifdef HAS_FLIT_FORMATS
  // Mask holds the value that one sideband write of both halves gave it
  logic mask_is_from_wide_write;
  always_ff @(posedge clk) begin
    if (rst) mask_is_from_wide_write <= 1'b0;
    else if (bus_accepted && a_opcode != GET &&
        a_address[14:2] == PL_ERROR_MASK_ADDRESS[14:2]) begin
      mask_is_from_wide_write <= 1'b0;
    end else if (sideband_writes &&
        sb_address == 24'(PL_ERROR_MASK_ADDRESS)) begin
      mask_is_from_wide_write <= sb_is_64 && sb_be == '1;
    end
  end
`endif

  ////////////////
  // Assertions //
  ////////////////
  assert_interrupt_link_event_matches_status: assert property (
      bus_reads_word(LINK_STATUS_ADDRESS) |->
          link_event == (enabled_events != '0)
  );

  assert_interrupt_link_error_matches_status: assert property (
      bus_reads_word(LINK_STATUS_ADDRESS) |->
          link_error == (enabled_errors != '0)
  );

  assert_interrupt_training_raised: assert property (
      bus_reads_word(TRAIN_STATUS_ADDRESS) |->
          training == (results_pending && enable[MODE_ENABLE][2])
  );

  assert_interrupt_protocol_error_raised: assert property (
      bus_reads_word(PL_ERROR_STATUS_ADDRESS) |->
          pl_error == (d_data[0] && !enable[MASK_ENABLE][0])
  );

  ////////////
  // Covers //
  ////////////
  for (genvar i = 0; i < 2; i++) begin : g_event
    cover_interrupt_single_link_event: cover property (
        bus_reads_word(LINK_STATUS_ADDRESS) && link_event &&
            enabled_events == 2'(1 << i)
    );
  end
  for (genvar i = 0; i < 3; i++) begin : g_error
    cover_interrupt_single_link_error: cover property (
        bus_reads_word(LINK_STATUS_ADDRESS) && link_error &&
            enabled_errors == 3'(1 << i)
    );
  end

  cover_interrupt_disabled_events_ignored: cover property (
      bus_reads_word(LINK_STATUS_ADDRESS) && d_data[21:17] == '1 && !link_event &&
          !link_error
  );

  cover_interrupt_training_raised: cover property (
      bus_reads_word(TRAIN_STATUS_ADDRESS) && training
  );

  cover_interrupt_training_disabled: cover property (
      bus_reads_word(TRAIN_STATUS_ADDRESS) && results_pending && !training
  );

  cover_interrupt_protocol_error_raised: cover property (
      bus_reads_word(PL_ERROR_STATUS_ADDRESS) && pl_error
  );

  // Clearing the status alone deasserts the interrupt
  cover_interrupt_protocol_error_cleared: cover property (
      pl_error ##1 !pl_error && !enable[MASK_ENABLE][0]
  );

`ifdef HAS_FLIT_FORMATS
  // One sideband write of the mask and the parity status takes effect
  for (genvar i = 0; i < 2; i++) begin : g_wide_write
    cover_interrupt_mask_read_after_wide_write: cover property (
        bus_reads_word(PL_ERROR_MASK_ADDRESS) && mask_is_from_wide_write &&
            d_data[0] == 1'(i)
    );
  end
`endif

endmodule

bind D2DAdapterRegsView interrupts_fv #(
  .LINK_STATUS_ADDRESS(15'(verif_cfg_pkg::LINK_CAPABILITY_BASE + 'h8)),
  .LINK_NOTIFY_ADDRESS(15'(verif_cfg_pkg::LINK_CAPABILITY_BASE + 'hc)),
  .TRAIN_MODE_ADDRESS(15'h3040), .TRAIN_STATUS_ADDRESS(15'h3054),
  .PL_ERROR_STATUS_ADDRESS(15'h4014), .PL_ERROR_MASK_ADDRESS(15'h4018)
) u_interrupts (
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
  .link_event(irq_0), .link_error(irq_1), .training(irq_2),
  .pl_error(irq_3));
