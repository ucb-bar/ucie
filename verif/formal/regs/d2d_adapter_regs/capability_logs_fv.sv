// Logs of the sent {AdvCap.Adapter} and of the final {FinCap.Adapter}. Each
// bit that was 1 in the message reads 1 until software writes 1 to it. A 1 from
// an earlier Link that was 0 in the last message is left undefined, as the text
// allows both readings.

module capability_logs_fv #(
  // Address of the lower word of each log
  parameter logic [14:0] ADVERTISED_LOG_ADDRESS,
  parameter logic [14:0] FINALIZED_LOG_ADDRESS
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

  // One cycle for each sent {AdvCap.Adapter}, with its 64 bits.
  // d2d_adapter_exchange_fv in d2d_adapter proves that the pulse comes once per
  // message and in time, see assert_adapter_exchange_logged_once,
  // assert_adapter_exchange_logged_cause and the rule with LOGGED_WITHIN.
  input logic caps_sent,
  input logic [63:0] caps
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int WORD_COUNT = 4;
  localparam logic [WORD_COUNT-1:0][14:0] WORD_ADDRESS =
    {FINALIZED_LOG_ADDRESS + 15'h4, FINALIZED_LOG_ADDRESS,
        ADVERTISED_LOG_ADDRESS + 15'h4, ADVERTISED_LOG_ADDRESS};

  logic [WORD_COUNT-1:0][31:0] log, known_bits, bits, to;

  // Neither die sends a {FinCap.Adapter} in Raw Format
  wire [WORD_COUNT-1:0][31:0] sent_ones = {64'h0, caps_sent ? caps : 64'h0};
  wire [WORD_COUNT-1:0][31:0] sent_zeros = {64'h0, caps_sent ? ~caps : 64'h0};
  wire [WORD_COUNT-1:0][31:0] clears = bits & to;
  always_ff @(posedge clk) begin
    if (rst || link_rst) begin
      log <= '0;
      known_bits <= '1;
    end else begin
      log <= log & ~clears | sent_ones;
      known_bits <=
          (known_bits | clears) & ~(sent_zeros & log & ~clears) | sent_ones;
    end
  end
  for (genvar w = 0; w < WORD_COUNT; w++) begin : g_word
    register_word_fv u_word (
      .at(WORD_ADDRESS[w]), .paired(1'b1),
      .care(known_bits[w]), .value(log[w]), .bits(bits[w]), .to(to[w]),
      .clk, .rst, .a_valid, .a_ready, .a_opcode, .a_address, .a_mask, .a_data,
      .d_valid, .d_data, .sb_valid, .sb_ready, .sb_write, .sb_is_64,
      .sb_address, .sb_be, .sb_data, .sb_resp_valid, .sb_resp_ready,
      .sb_resp_data, .sb_resp_unsupported);
  end

  cover_capability_log_message_sent: cover property (caps_sent && caps != '0);

  cover_capability_log_cleared_and_set_again: cover property (
      (log[0] & clears[0]) != '0 && !caps_sent ##[1:$]
        log[0] == '0 ##[1:$] caps_sent && caps[31:0] != '0
  );

  cover_capability_log_cleared_as_message_sent: cover property (
      caps_sent && (caps[31:0] & clears[0]) != '0
  );

endmodule

bind D2DAdapterRegsView capability_logs_fv #(
  .ADVERTISED_LOG_ADDRESS(15'(verif_cfg_pkg::LINK_TEST_BASE - 32'h1100 +
      32'h54)),
  .FINALIZED_LOG_ADDRESS(15'(verif_cfg_pkg::LINK_TEST_BASE - 32'h1100 + 32'h5c))
) u_capability_logs (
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
  .caps_sent(dut.io_regs_sideband_advCapAdapter_valid),
  .caps(dut.io_regs_sideband_advCapAdapter_bits));
