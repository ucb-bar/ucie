// Registers of the flit formats. Software reads which are built, chooses
// those that the Adapter may advertise and reads which one the Link negotiated.
// Each flit or Retry error has its own place in the logs, and an error that
// Retry can't correct takes the Link down. Software can also request CRC
// errors.

module adapter_flit_regs_fv
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
#(
  // Link Capability, followed by Control and Status
  parameter logic [14:0] CAPABILITY,

  // Adapter's registers in the D2D and PHY register block
  parameter logic [14:0] BLOCK,

  // Vendor registers of the Adapter
  parameter logic [14:0] VENDOR,

  // Clocks from an error to the request for LinkError
  parameter int DOWN_CLOCKS = 4
) (
  input logic clk,
  input logic rst,

  // Software's Link reset and the Adapter's reset
  input logic link_rst,
  input logic controller_rst,

  // Register bus
  input logic a_valid,
  input logic a_ready,
  input logic [2:0] a_opcode,
  input logic [14:0] a_address,
  input logic [3:0] a_mask,
  input logic [31:0] a_data,
  input logic [31:0] d_data,

  // Accesses over the sideband, of the remote or of the Protocol Layer
  input logic sb_valid,
  input logic sb_ready,
  input logic sb_write,
  input logic sb_is_64,
  input logic [23:0] sb_address,
  input logic [7:0] sb_be,
  input logic [63:0] sb_data,

  // Formats the Adapter may advertise, with Format 2 in bit 0
  input logic [4:0] enabled,

  // Format as the Protocol Layer receives it
  input logic [3:0] format,
  input logic flit_error,

  // Errors that Retry corrects
  input logic crc_error,
  input logic replay_timeout,
  input logic lost_place,

  // Errors that Retry can't correct
  input logic bad_ack,
  input logic bad_number,
  input logic buffer_error,
  input logic ack_timeout,

  // Any other timeout that the Adapter logs
  input logic other_timeout,
  input logic exchange_done,
  input logic [1:0] inject_enable,
  input logic [1:0] inject_count,
  input logic inject_busy,

  // Parity between the flits, with the parity bytes that were wrong
  input logic parity_tx_enable,
  input logic parity_rx_enable,
  input logic [2:0] parity_inserts,
  input logic parity_nak,
  input logic [63:0] parity_errors,
  input logic parity_tx_runs,
  input logic parity_rx_runs,
  input logic [2:0] lane_config,
  input logic lp_linkerror,
  input logic [3:0] rdi_sts
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;
  localparam logic [4:0] BUILT = 5'(FORMATS >> 2);
  localparam logic [14:0] CONTROL = CAPABILITY + 15'h4;
  localparam logic [14:0] STATUS = CAPABILITY + 15'h8;
  localparam logic [14:0] ERRORS = BLOCK + 15'h10;
  localparam logic [14:0] CORRECTABLE = BLOCK + 15'h1c;
  localparam logic [14:0] HEADER_LOG_2 = BLOCK + 15'h2c;
  localparam logic [14:0] TESTING = BLOCK + 15'h30;
  localparam logic [14:0] PARITY_LOG = BLOCK + 15'h34;
  localparam logic [14:0] PARITY_STATUS = VENDOR + 15'h1c;

  // Bits of the uncorrectable errors
  localparam int TIMEOUT = 0, INTERNAL_ERROR = 2;

  // Bits of the correctable errors
  localparam int CRC_ERROR = 0, CORRECTED_ERROR = 2, PARITY_ERROR = 4;
  localparam logic [3:0] RETRY_TIMEOUT = 4'b0100;

  wire hit = a_valid && a_ready;
  function automatic logic reads(input logic [14:0] at);
    return hit && a_opcode == GET && a_address[14:2] == at[14:2];
  endfunction

  // Bits of a word that a write enables in this cycle, and their value
  function automatic logic [63:0] written(input logic [14:0] at);
    logic bus, low, high;
    logic [3:0] be;
    bus = hit && a_opcode != GET && a_address[14:2] == at[14:2];
    low = sb_valid && sb_ready && sb_write && sb_address == 24'(at) &&
      !(sb_is_64 && at[2]);
    high = sb_valid && sb_ready && sb_write && sb_is_64 && at[2] &&
      sb_address == 24'(at - 15'h4);
    be = bus ? a_mask : low ? sb_be[3:0] : high ? sb_be[7:4] : '0;
    return {bus ? a_data : high ? sb_data[63:32] : sb_data[31:0],
            {8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
  endfunction

  /////////////
  // Formats //
  /////////////
  wire [31:0] to_control, control_bits;
  assign {to_control, control_bits} = written(CONTROL);
  logic [4:0] asked;

  // Registers reset synchronously
  always_ff @(posedge clk) begin
    if (rst || link_rst) begin
      asked <= BUILT;
    end else begin
      asked <= asked & ~control_bits[17:13] |
        to_control[17:13] & control_bits[17:13];
    end
  end

  assert_flit_regs_built_formats_in_capability: assert property (
      reads(CAPABILITY) |-> d_data[15:11] == BUILT
  );

  // Second stack and the PCIe formats aren't implemented
  assert_flit_regs_second_stack_not_advertised: assert property (
      reads(CAPABILITY) |-> !d_data[9] && d_data[18:16] == '0
  );

  assert_flit_regs_control_reads_back_write: assert property (
      reads(CONTROL) && !link_rst |-> d_data[17:13] == asked
  );

  // Bit for a format that isn't built has no effect
  assert_flit_regs_enabled_formats_match_control: assert property (!link_rst |->
    enabled == (asked & BUILT));

  assert_flit_regs_status_shows_format: assert property (
      reads(STATUS) |-> d_data[25:22] == format
  );

  //////////////////////
  // Link-down errors //
  //////////////////////
  wire internal = flit_error || bad_ack || bad_number || buffer_error;
  wire [31:0] to_errors, errors_bits;
  assign {to_errors, errors_bits} = written(ERRORS);
  logic owed;
  always_ff @(posedge clk) begin
    if (rst) begin
      owed <= 1'b0;
    end else begin
      owed <= internal || owed && !(errors_bits[INTERNAL_ERROR] &&
        to_errors[INTERNAL_ERROR]);
    end
  end

  assert_flit_regs_flit_error_logged: assert property (
      reads(ERRORS) && owed |-> d_data[INTERNAL_ERROR]
  );

  // Regardless of the mask
  assert_flit_regs_flit_error_takes_link_down: assert property (
      disable iff (rst || controller_rst || link_rst)
      internal || ack_timeout |->
      ##[0:DOWN_CLOCKS] lp_linkerror || rdi_sts == STS_LINKERROR
  );

  // Log keeps the reason of the first timeout since software's last clear
  logic timed_out, first_is_ack;
  wire timeout_kept = timed_out &&
    !(errors_bits[TIMEOUT] && to_errors[TIMEOUT]);
  always_ff @(posedge clk) begin
    if (rst) begin
      {timed_out, first_is_ack} <= '0;
    end else begin
      timed_out <= ack_timeout || other_timeout || timeout_kept;
      if ((ack_timeout || other_timeout) && !timeout_kept) begin
        first_is_ack <= !other_timeout;
      end
    end
  end

  assert_flit_regs_timeout_logged: assert property (
      reads(ERRORS) && timed_out |-> d_data[TIMEOUT]
  );

  assert_flit_regs_first_timeout_reason_logged: assert property (
      reads(HEADER_LOG_2) && timed_out && first_is_ack |->
      d_data[3:0] == RETRY_TIMEOUT
  );

  assert_flit_regs_negotiated_format_logged: assert property (
      reads(HEADER_LOG_2) && exchange_done && $past(exchange_done) |->
      d_data[17:14] == $past(format)
  );

  //////////////////////////////
  // Retry-correctable errors //
  //////////////////////////////
  wire [31:0] to_correctable, correctable_bits;
  assign {to_correctable, correctable_bits} = written(CORRECTABLE);
  logic crc_owed, corrected_owed;
  always_ff @(posedge clk) begin
    if (rst) begin
      {crc_owed, corrected_owed} <= '0;
    end else begin
      crc_owed <= crc_error || crc_owed && !(correctable_bits[CRC_ERROR] &&
        to_correctable[CRC_ERROR]);
      corrected_owed <= replay_timeout || lost_place || corrected_owed &&
        !(correctable_bits[CORRECTED_ERROR] &&
          to_correctable[CORRECTED_ERROR]);
    end
  end

  // No other event sets this bit
  assert_flit_regs_crc_error_logged: assert property (
      reads(CORRECTABLE) |-> d_data[CRC_ERROR] == crc_owed
  );

  assert_flit_regs_corrected_error_logged: assert property (
      reads(CORRECTABLE) && corrected_owed |-> d_data[CORRECTED_ERROR]
  );

  //////////////////////////
  // Requested CRC errors //
  //////////////////////////
  wire [31:0] to_testing, testing_bits;
  assign {to_testing, testing_bits} = written(TESTING);
  logic [3:0] inject;
  always_ff @(posedge clk) begin
    if (rst || link_rst) begin
      inject <= '0;
    end else begin
      inject <= inject & ~testing_bits[16:13] |
        to_testing[16:13] & testing_bits[16:13];
    end
  end

  assert_flit_regs_injection_setting_matches_register: assert property (!link_rst |->
    {inject_count, inject_enable} == inject);

  assert_flit_regs_injection_register_reads_back: assert property (
      reads(TESTING) && !link_rst |->
      d_data[17:13] == {inject_busy, inject}
  );

  ////////////
  // Parity //
  ////////////
  // Every build with a flit format has parity, and reports it
  assert_flit_regs_parity_capability_matches_build: assert property (
      reads(CAPABILITY) |-> d_data[19] == (BUILT != '0)
  );
  logic [4:0] parity_set;
  always_ff @(posedge clk) begin
    if (rst || link_rst) begin
      parity_set <= '0;
    end else begin
      parity_set <= parity_set & ~testing_bits[8:4] |
        to_testing[8:4] & testing_bits[8:4];
    end
  end

  assert_flit_regs_parity_setting_matches_register: assert property (!link_rst |->
    {parity_inserts, parity_rx_enable, parity_tx_enable} == parity_set);

  assert_flit_regs_parity_setting_reads_back: assert property (
      reads(TESTING) && !link_rst |-> d_data[8:4] == parity_set
  );

  assert_flit_regs_parity_status_matches_adapter: assert property (reads(PARITY_STATUS) |->
    d_data[1:0] == {parity_rx_runs, parity_tx_runs});

  cover_flit_regs_parity_on_one_side: cover property (
      reads(PARITY_STATUS) && parity_tx_runs != parity_rx_runs
  );

  // At x4 and up the parity bytes are spread over the Lanes in turn. On a Link
  // with more Lanes than the log has bits, each byte has its own bit. All
  // errors arrive while RDI is in Active, and the PHY's width applies to them
  // only then.
  logic [2:0] last_lanes;
  always_ff @(posedge clk or posedge controller_rst) begin
    if (controller_rst) last_lanes <= '0;
    else if (rdi_sts == STS_ACTIVE) last_lanes <= lane_config;
  end
  wire [2:0] lanes = rdi_sts == STS_ACTIVE ? lane_config : last_lanes;
  logic [63:0] lane_errors;
  always_comb begin
    lane_errors = '0;
    for (int i = 0; i < 64; i++) begin
      lane_errors[lanes < 3'd4 ? 6'(i) & ((6'd4 << lanes) - 6'd1) :
                  6'(i)] |= parity_errors[i];
    end
  end
  wire [63:0] to_log, log_bits;
  assign {to_log[31:0], log_bits[31:0]} = written(PARITY_LOG);
  assign {to_log[63:32], log_bits[63:32]} = written(PARITY_LOG + 15'h4);
  logic [63:0] log_owed;
  logic nak_owed, parity_owed;
  always_ff @(posedge clk) begin
    if (rst) begin
      parity_owed <= 1'b0;
    end else begin
      parity_owed <= parity_errors != '0 || parity_owed &&
        !(correctable_bits[PARITY_ERROR] && to_correctable[PARITY_ERROR]);
    end
  end

  // Unlike the status these aren't sticky
  always_ff @(posedge clk) begin
    if (rst || link_rst) begin
      {log_owed, nak_owed} <= '0;
    end else begin
      log_owed <= lane_errors | log_owed & ~(to_log & log_bits);
      nak_owed <= parity_nak || nak_owed && !(testing_bits[9] &&
        to_testing[9]);
    end
  end

  // One property for each Lane, as a single property for all Lanes is too large
  // to prove
  for (genvar i = 0; i < 32; i++) begin : g_log
    assert_flit_regs_parity_log_bit_per_lane: assert property (
        (reads(PARITY_LOG) && !link_rst |-> d_data[i] == log_owed[i]) and
        (reads(PARITY_LOG + 15'h4) && !link_rst |->
         d_data[i] == log_owed[32 + i])
    );
  end

  assert_flit_regs_parity_nak_logged: assert property (
      reads(TESTING) && !link_rst |-> d_data[9] == nak_owed
  );

  assert_flit_regs_parity_error_status_matches_reference: assert property (
      reads(CORRECTABLE) |-> d_data[PARITY_ERROR] == parity_owed
  );

  ////////////
  // Covers //
  ////////////
  cover_flit_regs_turned_off: cover property (enabled == '0 && asked == '0);
  if (BUILT != '1) begin : g_left_out
    cover_flit_regs_not_built: cover property ((asked & ~BUILT) != '0);
  end

  cover_flit_regs_error_logged: cover property (reads(ERRORS) && owed);

  cover_flit_regs_retry_failure_logged: cover property (
      ack_timeout ##[0:DOWN_CLOCKS] lp_linkerror
  );

  cover_flit_regs_retry_timeout_first: cover property (
      reads(HEADER_LOG_2) && timed_out && first_is_ack
  );

  cover_flit_regs_crc_error_cleared: cover property (
      reads(CORRECTABLE) && crc_owed ##[1:$] reads(CORRECTABLE) && !crc_owed
  );

  cover_flit_regs_injection_busy_read: cover property (reads(TESTING) && inject_busy);

  cover_flit_regs_parity_nak_logged: cover property (reads(TESTING) && nak_owed);

  cover_flit_regs_parity_error_on_one_lane: cover property (
      reads(PARITY_LOG) && log_owed[31:0] != '0 ##[1:$]
      reads(PARITY_LOG) && log_owed[31:0] == '0
  );

  cover_flit_regs_link_down_by_error: cover property (flit_error ##[0:DOWN_CLOCKS] lp_linkerror);

endmodule

// Runtime Link Test's register is at offset 1100h in the register block
bind D2DAdapterRegsView adapter_flit_regs_fv #(
  .CAPABILITY(15'(verif_cfg_pkg::LINK_CAPABILITY_BASE)),
  .BLOCK(15'(verif_cfg_pkg::LINK_TEST_BASE - 32'h1100)),
  .VENDOR(15'(verif_cfg_pkg::ADAPTER_VENDOR_BASE))
) u_fv (
  .clk, .rst(dom_rst), .link_rst(ctrl_linkReset), .controller_rst,
  .a_valid(bus_a_valid), .a_ready(bus_a_ready), .a_opcode(bus_a_bits_opcode),
  .a_address(bus_a_bits_address), .a_mask(bus_a_bits_mask),
  .a_data(bus_a_bits_data), .d_data(bus_d_bits_data),
  .sb_valid(dut.io_regs_sidebandRegTarget_req_valid),
  .sb_ready(dut.io_regs_sidebandRegTarget_req_ready),
  .sb_write(dut.io_regs_sidebandRegTarget_req_bits_write),
  .sb_is_64(dut.io_regs_sidebandRegTarget_req_bits_is64),
  .sb_address(dut.io_regs_sidebandRegTarget_req_bits_logicalOffset),
  .sb_be(dut.io_regs_sidebandRegTarget_req_bits_be),
  .sb_data(dut.io_regs_sidebandRegTarget_req_bits_wdata),
  .enabled(dut.io_regs_flit_formatEnable),
  .format(proto_status_negotiatedFlitFormat),
  .flit_error(dut.d2dMainband.io_state_flit_error),
  .crc_error(dut.d2dMainband.io_state_flit_retry_crcError),
  .replay_timeout(dut.d2dMainband.io_state_flit_retry_events_timedOut),
  .lost_place(dut.d2dMainband.io_state_flit_retry_lostPlace),
  .bad_ack(dut.d2dMainband.io_state_flit_retry_events_badAck),
  .bad_number(dut.d2dMainband.io_state_flit_retry_badNumber),
  .buffer_error(dut.d2dMainband.io_state_flit_retry_events_bufferError),
  .ack_timeout(dut.retry.io_ackTimeout),
  .other_timeout(dut.linkManager.io_timeout_valid ||
    dut.io_regs_remoteRegAccessTimeout),
  .exchange_done(dut.io_regs_paramExchSuccess),
  .inject_enable(dut.d2dMainband.io_state_flit_injection_regs_enable),
  .inject_count(dut.d2dMainband.io_state_flit_injection_regs_count),
  .inject_busy(dut.d2dMainband.io_state_flit_injection_busy),
  .parity_tx_enable(dut.linkManager.parity.io_regs_txEnable),
  .parity_rx_enable(dut.linkManager.parity.io_regs_rxEnable),
  .parity_inserts(dut.linkManager.parity.io_regs_inserts),
  .parity_nak(dut.linkManager.parity.io_nakReceived),
  .parity_errors(dut.d2dMainband.io_state_flit_parity_errors),
  .parity_tx_runs(dut.linkManager.parity.io_mainband_tx),
  .parity_rx_runs(dut.linkManager.parity.io_mainband_rx),
  .lane_config(rdi_plLnkCfg),
  .lp_linkerror(rdi_lpLinkError), .rdi_sts(rdi_plStateSts));

// Start of a trace is a reset like any other, and every reset has a clock
// edge, as d2d_adapter_regs also assumes
module adapter_flit_regs_reset_props (
  input logic clk,
  input logic rst,
  input logic chip_rst,
  input logic dom_rst
);

  logic started, clocked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) started <= 1'b0;
    else started <= 1'b1;
  end
  always_ff @(posedge clk or negedge dom_rst) begin
    if (!dom_rst) clocked <= 1'b0;
    else clocked <= 1'b1;
  end

  assume_adapter_regs_chip_reset_at_start: assume property (
      @(posedge clk) disable iff (rst) !started |-> chip_rst
  );

  assume_adapter_regs_clock_before_reset_release: assume property (
      @(negedge dom_rst) disable iff (rst) clocked
  );

endmodule

bind D2DAdapterRegsView adapter_flit_regs_reset_props u_reset (.*);
