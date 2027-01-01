// Registers that describe the register map, the registers of features that
// the build lacks, and two writable ones with no other writer. Each must read
// as documented over the register bus and the sideband, and a write must change
// its own bits only.

module fixed_registers_fv #(
  // Block offsets from the DVSEC, one locator each
  parameter logic [14:0] D2D_PHY_ADDRESS,
  parameter logic [14:0] PHY_VENDOR_ADDRESS,
  parameter logic [14:0] ADAPTER_VENDOR_ADDRESS
) (
  input logic clk,
  input logic rst,

  // Software's reset of the registers that are not sticky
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

  // Software requests to the Protocol Layer
  input logic asks_link_reset,
  input logic asks_disable,
  input logic asks_link_error
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [15:0] UCIE_CONSORTIUM_ID = 16'hD2DE;

  // Register Block Identifiers
  localparam logic [3:0] D2D_PHY_ID = 4'h0, ADAPTER_VENDOR_ID = 4'h2,
                         PHY_VENDOR_ID = 4'h3;
  localparam int LOCATOR_COUNT = 3;

  // Three locators give a host 84 bytes and are encoded as 1h
  localparam logic [11:0] DVSEC_BYTES = 12'd84;
  localparam logic [2:0] THREE_LOCATORS = 3'h1;

  // Host's locator has no Base Address Register, so its low bits read 0
  function automatic logic [31:0] locator(
      input logic [3:0] id, input logic [14:0] base);
    return {20'(base[14:12]), 5'h0, id, 3'h0};
  endfunction

  typedef struct packed {
    logic [14:0] at;
    logic [31:0] value;

    // Bits that software writes
    logic [31:0] writable_bits;
  } word_t;

  localparam int DVSEC_WORDS = 11;
  localparam word_t [DVSEC_WORDS-1:0] DVSEC = {
    // Capability header, no other capability follows
    word_t'{15'h00, {12'h0, 4'h1, 16'h0023}, 32'h0},
    word_t'{15'h04, {DVSEC_BYTES, 4'h0, UCIE_CONSORTIUM_ID}, 32'h0},

    // Host has the mailbox
    word_t'{15'h08, {12'h0, 1'b1, THREE_LOCATORS, 16'h0}, 32'h0},
    word_t'{15'h1C, locator(D2D_PHY_ID, D2D_PHY_ADDRESS), 32'h0},
    word_t'{15'h20, 32'h0, 32'h0},
    word_t'{15'h24, locator(PHY_VENDOR_ID, PHY_VENDOR_ADDRESS), 32'h0},
    word_t'{15'h28, 32'h0, 32'h0},
    word_t'{15'h2C, locator(ADAPTER_VENDOR_ID, ADAPTER_VENDOR_ADDRESS), 32'h0},
    word_t'{15'h30, 32'h0, 32'h0},

    // Reserved, before the mailbox
    word_t'{15'h34, 32'h0, 32'h0},

    // Requester ID, for the interrupts of a host
    word_t'{15'h4C, 32'h0, 32'h00FF_FFFF}};

  localparam int BLOCK_WORDS = 18;
  localparam word_t [BLOCK_WORDS-1:0] BLOCKS = {
    // Each block header has four words, the last one reserved
    word_t'{D2D_PHY_ADDRESS + 15'h0, {16'h0, UCIE_CONSORTIUM_ID}, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'h4, 32'h0, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'h8, 32'h2000, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'hC, 32'h0, 32'h0},

    // Parity Logs. Raw Format has no parity, so no log records an error,
    // and in a build with flit formats adapter_flit_regs handles the first one.
    word_t'{D2D_PHY_ADDRESS + 15'h34, 32'h0, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'h38, 32'h0, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'h3C, 32'h0, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'h40, 32'h0, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'h44, 32'h0, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'h48, 32'h0, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'h4C, 32'h0, 32'h0},
    word_t'{D2D_PHY_ADDRESS + 15'h50, 32'h0, 32'h0},

    // No Lane is redundant, so clocks, Track and Valid report No Repair
    word_t'{D2D_PHY_ADDRESS + 15'h1134, 32'h0000_0FFF, 32'h0},

    // NULL capability
    word_t'{D2D_PHY_ADDRESS + 15'h1200, 32'h0, 32'h0},
    word_t'{ADAPTER_VENDOR_ADDRESS + 15'h4, 32'h0, 32'h0},
    word_t'{ADAPTER_VENDOR_ADDRESS + 15'h8, 32'h1000, 32'h0},
    word_t'{ADAPTER_VENDOR_ADDRESS + 15'hC, 32'h0, 32'h0},

    // Requests of the Protocol Layer
    word_t'{ADAPTER_VENDOR_ADDRESS + 15'h10, 32'h0, 32'h0000_0007}};

  localparam int WORDS = DVSEC_WORDS + BLOCK_WORDS;
  localparam word_t [WORDS-1:0] ALL_WORDS = {DVSEC, BLOCKS};
  localparam int REQUESTS_WORD = 0;

  // Whether the other half of its aligned 64 bits is a register too
  function automatic logic is_paired(input logic [14:0] at);
    return !(at inside {D2D_PHY_ADDRESS + 15'h1134,
        D2D_PHY_ADDRESS + 15'h1200});
  endfunction

  // One arbitrary register, constant over the trace
  logic [$clog2(WORDS)-1:0] tracked_word_idx;

  assume_fixed_register_tracked_word_stable: assume property (
      @(posedge clk) disable iff (1'b0) int'(tracked_word_idx) < WORDS
          ##1 $stable(tracked_word_idx)
  );
  word_t tracked_word;
  assign tracked_word = ALL_WORDS[tracked_word_idx];
`ifdef HAS_FLIT_FORMATS
  wire [31:0] care = tracked_word.at inside {D2D_PHY_ADDRESS + 15'h34, D2D_PHY_ADDRESS + 15'h38} ?
    '0 : '1;
`else
  wire [31:0] care = '1;
`endif

  logic [31:0] value, bits, to;
  wire [31:0] set_bits = bits & tracked_word.writable_bits;
  always_ff @(posedge clk) begin
    if (rst || link_rst) value <= tracked_word.value;
    else value <= value & ~set_bits | to & set_bits;
  end
  register_word_fv u_word (
    .at(tracked_word.at), .paired(is_paired(tracked_word.at)),
    .clk, .rst, .a_valid, .a_ready, .a_opcode, .a_address, .a_mask, .a_data,
    .d_valid, .d_data, .sb_valid, .sb_ready, .sb_write, .sb_is_64,
    .sb_address, .sb_be, .sb_data, .sb_resp_valid, .sb_resp_ready,
    .sb_resp_data, .sb_resp_unsupported, .care, .value, .bits, .to);

  assert_fixed_register_request_pins_match_register: assert property (
      int'(tracked_word_idx) == REQUESTS_WORD |->
        {asks_link_error, asks_disable, asks_link_reset} == value[2:0]
  );
  for (genvar w = 0; w < WORDS; w++) begin : g_each
    cover_fixed_register_each_word_read: cover property (
        int'(tracked_word_idx) == w && a_valid && a_ready && a_opcode == 3'd4 &&
          a_address[14:2] == ALL_WORDS[w].at[14:2]
    );
  end

  cover_fixed_register_all_requests_made: cover property (
      asks_link_reset && !asks_disable && !asks_link_error ##[1:3]
        !asks_link_reset && asks_disable ##[1:3] asks_link_error
  );

  cover_fixed_register_link_reset_clears_requests: cover property (
      asks_link_error ##1 link_rst ##1 !asks_link_error
  );

endmodule

bind D2DAdapterRegsView fixed_registers_fv #(
  .D2D_PHY_ADDRESS(15'(verif_cfg_pkg::D2D_PHY_BASE)),
  .PHY_VENDOR_ADDRESS(15'(verif_cfg_pkg::PHY_VENDOR_BASE)),
  .ADAPTER_VENDOR_ADDRESS(15'(verif_cfg_pkg::ADAPTER_VENDOR_BASE))
) u_fixed (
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
  .asks_link_reset(proto_ctrl_requestLinkReset),
  .asks_disable(proto_ctrl_requestDisable),
  .asks_link_error(proto_ctrl_requestLinkError));
