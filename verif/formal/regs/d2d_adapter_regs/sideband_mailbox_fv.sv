// Sideband Mailbox from the register bus to the access requested of the
// Adapter. The remote may write the registers over the sideband. A 1 written to
// the trigger starts one access with the header and data registers, and reads 1
// until the status and read data are valid.

module sideband_mailbox_fv #(
  parameter logic [14:0] BASE_ADDRESS,

  // No register follows the mailbox
  parameter bit IS_LAST
) (
  input logic clk,
  input logic rst,
  input logic link_rst,
  input logic controller_rst,

  // Register bus
  input logic a_valid,
  input logic a_ready,
  input logic [2:0] a_opcode,
  input logic [1:0] a_size,
  input logic [14:0] a_address,
  input logic [3:0] a_mask,
  input logic [31:0] a_data,
  input logic d_valid,
  input logic d_ready,
  input logic [31:0] d_data,

  // Accesses of the remote
  input logic remote_valid,
  input logic remote_ready,
  input logic remote_write,
  input logic remote_is_64,
  input logic [23:0] remote_address,
  input logic [7:0] remote_be,
  input logic [63:0] remote_data,

  // Access to the Adapter and its response
  input logic req_valid,
  input logic req_ready,
  input logic [4:0] req_opcode,
  input logic [7:0] req_be,
  input logic [23:0] req_addr,
  input logic [63:0] req_wdata,
  input logic rsp_valid,
  input logic rsp_ready,
  input logic [1:0] rsp_status,
  input logic [63:0] rsp_rdata
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcodes for a register access
  localparam logic [2:0] PUT_FULL = 3'd0;
  localparam logic [2:0] PUT_PARTIAL = 3'd1;
  localparam logic [2:0] GET = 3'd4;

  // Mailbox registers by word, Control and Status share the last word
  typedef enum logic [2:0] {
    INDEX_LOW, INDEX_HIGH, DATA_LOW, DATA_HIGH, CONTROL
  } word_e;
  localparam int WORD_COUNT = 5;

  // Status codes
  localparam logic [1:0] STATUS_UNSUPPORTED = 2'b01;
  localparam logic [1:0] STATUS_SUCCESS = 2'b11;

  // Opcode, byte enables and address after reset, a 32 bit configuration read
  localparam logic [31:0] INDEX_LOW_RESET = {19'h0, 8'h0F, 5'b00100};

  /////////
  // Bus //
  /////////
  assume_mailbox_bus_opcode_supported: assume property (
      a_valid |-> a_opcode inside {PUT_FULL, PUT_PARTIAL, GET}
  );

  assume_mailbox_bus_address_aligned: assume property (
      a_valid |-> a_size <= 2'd2 && (a_address & 15'((1 << a_size) - 1)) == '0
  );

  wire [12:0] word_idx = a_address[14:2] - BASE_ADDRESS[14:2];
  wire bus_accepted = a_valid && a_ready && word_idx < 13'(WORD_COUNT);
  wire bus_read = bus_accepted && a_opcode == GET;

  // Write changes each enabled byte, whatever fields it holds. A 64-bit
  // remote write covers two words and is refused as a whole if one of them does
  // not exist.
  wire [21:0] remote_word_idx = remote_address[23:2] - 22'(BASE_ADDRESS[14:2]);
  wire remote_aligned = remote_address[1:0] == '0 &&
                        !(remote_is_64 && remote_address[2]);
  wire remote_past_end = IS_LAST && remote_is_64 && |remote_be[7:4] &&
                         remote_word_idx == 22'(WORD_COUNT - 1);
  wire remote_writes = remote_valid && remote_ready && remote_write &&
                       remote_aligned && !remote_past_end;

  // Bits of each word that a write changes in this cycle, and their new
  // values
  logic [WORD_COUNT-1:0][31:0] bits, to;
  for (genvar register_word =
      0; register_word < WORD_COUNT; register_word++) begin : g_write
    wire low = remote_writes && remote_word_idx == 22'(register_word);
    wire high = remote_writes && remote_is_64 &&
        remote_word_idx + 22'd1 == 22'(register_word);
    wire bus_writes = bus_accepted && a_opcode != GET &&
        word_idx == 13'(register_word);
    wire [3:0] write_be = bus_writes ? a_mask :
      low ? remote_be[3:0] : high ? remote_be[7:4] : '0;
    assign bits[register_word] =
      {{8{write_be[3]}}, {8{write_be[2]}}, {8{write_be[1]}}, {8{write_be[0]}}};
    assign to[register_word] =
      bus_writes ? a_data : high ? remote_data[63:32] : remote_data[31:0];
  end
  function automatic logic [31:0] merge(
      input logic [31:0] previous_value, input word_e register_word);
    return previous_value & ~bits[register_word] | to[register_word] &
        bits[register_word];
  endfunction

  ///////////
  // Model //
  ///////////
  // A controller reset clears the PHY, the Adapter and their pending requests.
  // The reset applies to the mailbox immediately and until the first cycle
  // after it.
  logic controller_was_rst;
  always_ff @(posedge clk) controller_was_rst <= rst || controller_rst;
  wire controller_in_reset = controller_rst || controller_was_rst;

  typedef enum logic [1:0] {ACCESS_IDLE, ACCESS_SENDING,
      ACCESS_WAITING} access_e;
  access_e access_state;
  wire busy = access_state != ACCESS_IDLE;
  wire trigger = bits[CONTROL][0] && to[CONTROL][0] && !busy;
  wire resp_received = access_state == ACCESS_WAITING && rsp_valid;
  wire access_lost = busy && controller_in_reset;

  always_ff @(posedge clk) begin
    if (rst || link_rst) access_state <= ACCESS_IDLE;
    else if (access_lost || resp_received) access_state <= ACCESS_IDLE;
    else if (trigger) access_state <= ACCESS_SENDING;
    else if (access_state == ACCESS_SENDING && req_ready) begin
      access_state <= ACCESS_WAITING;
    end
  end

  // Last values that software wrote. The data is undefined while a read is
  // pending and after a failed one, until a byte of it is written again.
  logic [31:0] index_low;
  logic [4:0] address_high;
  logic [1:0][31:0] data;
  logic [1:0][31:0] data_known;

  // Access in progress
  logic [4:0] opcode;
  logic [7:0] be;
  logic [23:0] address;
  logic [1:0][31:0] wdata;
  logic [1:0][31:0] wdata_known;
  wire is_write = opcode[0];
  wire is_64_bit = opcode[3];

  always_ff @(posedge clk) begin
    if (rst || link_rst) begin
      index_low <= INDEX_LOW_RESET;
      address_high <= '0;
    end else begin
      index_low <= merge(index_low, INDEX_LOW);
      address_high <= 5'(merge(32'(address_high), INDEX_HIGH));
    end
  end
  for (genvar i = 0; i < 2; i++) begin : g_data
    localparam word_e WORD = i == 0 ? DATA_LOW : DATA_HIGH;
    always_ff @(posedge clk) begin
      if (rst || link_rst) {data_known[i], data[i]} <= {32'hFFFF_FFFF, 32'h0};
      else if (resp_received && !is_write) begin
        data_known[i] <= {32{rsp_status == STATUS_SUCCESS && (i == 0 ||
            is_64_bit)}};
        data[i] <= rsp_rdata[32 * i +: 32];
      end else if (trigger && !index_low[0]) data_known[i] <= '0;
      else if (!(busy && !is_write)) begin
        data_known[i] <= data_known[i] | bits[WORD];
        data[i] <= merge(data[i], WORD);
      end
    end
  end
  always_ff @(posedge clk) begin
    if (trigger) begin
      opcode <= index_low[4:0];
      be <= index_low[12:5];
      address <= {address_high, index_low[31:13]};
      wdata <= data;
      wdata_known <= data_known;
    end
  end

  // Status is valid from the end of an access, and writing 1 clears it
  logic status_known;
  logic [1:0] status;
  always_ff @(posedge clk) begin
    if (rst || link_rst || trigger) status_known <= 1'b0;
    else if (access_lost || resp_received) begin
      status_known <= 1'b1;
      status <= access_lost ? STATUS_UNSUPPORTED : rsp_status;
    end else begin
      status <= status & ~(bits[CONTROL][9:8] & to[CONTROL][9:8]);
    end
  end

  ////////////////////
  // Mailbox access //
  ////////////////////
  assert_mailbox_request_offered_until_accepted: assert property (
      access_state == ACCESS_SENDING && !controller_in_reset |-> req_valid
  );

  assert_mailbox_request_header_from_registers: assert property (
      req_valid |-> req_opcode == opcode && req_be == be && req_addr == address
  );

  assert_mailbox_write_data_from_registers: assert property (
      req_valid && is_write |->
        ((req_wdata[31:0] ^ wdata[0]) & wdata_known[0]) == '0 &&
        (!is_64_bit ||
          ((req_wdata[63:32] ^ wdata[1]) & wdata_known[1]) == '0)
  );

  // One trigger gives one access
  assert_mailbox_one_request_per_trigger: assert property (
      req_valid |-> access_state == ACCESS_SENDING
  );

  assert_mailbox_resp_ready_while_waiting: assert property (
      access_state == ACCESS_WAITING |-> rsp_ready
  );

  assert_mailbox_resp_only_when_pending: assert property (
      rsp_valid |-> access_state == ACCESS_WAITING || controller_in_reset
  );

  /////////////////
  // Read values //
  /////////////////
  // The bits that are defined at the time of the read, and their value
  logic [31:0] defined_bits, expected_value;
  always_comb begin
    defined_bits = '1;
    expected_value = '0;
    case (word_e'(word_idx[2:0]))
      INDEX_LOW: expected_value = index_low;
      INDEX_HIGH: expected_value = {27'h0, address_high};
      DATA_LOW: {defined_bits, expected_value} = {data_known[0], data[0]};
      DATA_HIGH: {defined_bits, expected_value} = {data_known[1], data[1]};
      default: begin
        defined_bits[9:8] = {2{status_known && !busy}};
        expected_value[9:8] = status;
        expected_value[0] = busy;
      end
    endcase
  end

  // Response is valid in the cycle of the read and held until accepted
  logic read_held;
  logic [31:0] held_defined_bits, held_value;
  wire [31:0] expected_read_defined = read_held ?
      held_defined_bits : defined_bits;
  wire [31:0] expected_read_value = read_held ? held_value : expected_value;
  always_ff @(posedge clk) begin
    if (rst) begin
      read_held <= 1'b0;
    end else begin
      read_held <= (bus_read || read_held) && !d_ready;
      held_defined_bits <= expected_read_defined;
      held_value <= expected_read_value;
    end
  end

  assert_mailbox_read_value: assert property (
      bus_read || read_held |->
        d_valid &&
            (d_data & expected_read_defined) ==
            (expected_read_value & expected_read_defined)
  );

  ////////////
  // Covers //
  ////////////
  for (genvar register_word =
      0; register_word < WORD_COUNT; register_word++) begin : g_word
    cover_mailbox_each_word_read: cover property (
        bus_read && word_idx == 13'(register_word) && defined_bits[0] &&
            expected_value != '0
    );
  end
  for (genvar s = 0; s < 4; s++) begin : g_status
    if (s != 2) begin : g_used
      cover_mailbox_each_status: cover property (
          resp_received && rsp_status == 2'(s)
      );
    end
  end

  cover_mailbox_read_64: cover property (
      resp_received && !is_write && is_64_bit && rsp_status == STATUS_SUCCESS
  );

  cover_mailbox_write_64: cover property (
      req_valid && req_ready && is_write && is_64_bit && &wdata_known
  );

  // Fields that span two bytes or more, with one of the bytes written alone
  wire partial_write = bus_accepted && a_opcode != GET && $onehot(a_mask);

  cover_mailbox_byte_enables_partly_written: cover property (
      partial_write && word_idx == 13'(INDEX_LOW) && a_mask[0] &&
        a_data[7:5] != index_low[7:5] ##1 !(busy || link_rst) ##[1:4]
        bus_read && word_idx == 13'(INDEX_LOW)
  );

  cover_mailbox_address_partly_written: cover property (
      partial_write && word_idx == 13'(INDEX_LOW) && a_mask[2] &&
        a_data[23:16] != index_low[23:16] ##1 !(busy || link_rst) ##[1:4]
        bus_read && word_idx == 13'(INDEX_LOW)
  );

  cover_mailbox_data_partly_written: cover property (
      partial_write && word_idx == 13'(DATA_LOW) && a_mask[1] &&
        a_data[15:8] != data[0][15:8] && !busy ##1
        bus_read && word_idx == 13'(DATA_LOW)
  );

  // One byte of the data is defined, the rest is not
  cover_mailbox_one_data_byte_known: cover property (
      bus_read && word_idx == 13'(DATA_LOW) && $onehot({data_known[0][0],
        data_known[0][8], data_known[0][16], data_known[0][24]})
  );

  cover_mailbox_triggered_by_remote: cover property (trigger && remote_writes);

  cover_mailbox_reset_while_sending: cover property (
      access_lost && access_state == ACCESS_SENDING
  );

  cover_mailbox_reset_while_waiting: cover property (
      access_lost && access_state == ACCESS_WAITING
  );

  cover_mailbox_access_after_loss: cover property (
      access_lost ##1 !controller_rst ##[1:$] resp_received
  );

endmodule

bind D2DAdapterRegsView sideband_mailbox_fv #(
  .BASE_ADDRESS(15'(verif_cfg_pkg::MAILBOX_BASE)),
  .IS_LAST(1'(verif_cfg_pkg::MAILBOX_IS_LAST))
) u_mailbox (
  .clk, .rst(dom_rst), .link_rst(ctrl_linkReset), .controller_rst,
  .a_valid(bus_a_valid), .a_ready(bus_a_ready), .a_opcode(bus_a_bits_opcode),
  .a_size(bus_a_bits_size), .a_address(bus_a_bits_address),
  .a_mask(bus_a_bits_mask), .a_data(bus_a_bits_data),
  .d_valid(bus_d_valid), .d_ready(bus_d_ready), .d_data(bus_d_bits_data),
  .remote_valid(dut.io_regs_sidebandRegTarget_req_valid),
  .remote_ready(dut.io_regs_sidebandRegTarget_req_ready),
  .remote_write(dut.io_regs_sidebandRegTarget_req_bits_write),
  .remote_is_64(dut.io_regs_sidebandRegTarget_req_bits_is64),
  .remote_address(dut.io_regs_sidebandRegTarget_req_bits_logicalOffset),
  .remote_be(dut.io_regs_sidebandRegTarget_req_bits_be),
  .remote_data(dut.io_regs_sidebandRegTarget_req_bits_wdata),
  .req_valid(dut.io_regs_mailboxSideband_req_valid),
  .req_ready(dut.io_regs_mailboxSideband_req_ready),
  .req_opcode(dut.io_regs_mailboxSideband_req_bits_opcode),
  .req_be(dut.io_regs_mailboxSideband_req_bits_be),
  .req_addr(dut.io_regs_mailboxSideband_req_bits_addr),
  .req_wdata(dut.io_regs_mailboxSideband_req_bits_wdata),
  .rsp_valid(dut.io_regs_mailboxSideband_resp_valid),
  .rsp_ready(dut.io_regs_mailboxSideband_resp_ready),
  .rsp_status(dut.io_regs_mailboxSideband_resp_bits_status),
  .rsp_rdata(dut.io_regs_mailboxSideband_resp_bits_rdata));
