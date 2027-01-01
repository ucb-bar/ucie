// One 32-bit register behind the register bus and the sideband. The parent
// applies the enabled write bits and supplies the expected read value.

module register_word_fv (
  input logic clk,
  input logic rst,

  // Register's address, and whether the other half of its aligned 64 bits
  // has a register. Both are constant.
  input logic [14:0] at,
  input logic paired,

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

  // Defined bits and their expected value
  input logic [31:0] care,
  input logic [31:0] value,

  // Bits that a write enables in this cycle, and their new value
  output logic [31:0] bits,
  output logic [31:0] to
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;

  wire bus_accessed = a_valid && a_ready && a_address[14:2] == at[14:2];
  wire bus_reads = bus_accessed && a_opcode == GET;
  wire bus_writes = bus_accessed && a_opcode != GET;

  // 64-bit sideband access can have the register in its upper half
  wire sideband_aligned = sb_address[1:0] == '0 && !(sb_is_64 && sb_address[2]);
  wire sideband_low = sideband_aligned && sb_address[23:2] == 22'(at[14:2]);
  wire sideband_high = sideband_aligned && sb_is_64 &&
              sb_address[23:2] + 22'd1 == 22'(at[14:2]);
  wire sideband_accessed = sb_valid && sb_ready && (sideband_low ||
      sideband_high);
  wire [3:0] sideband_word_be = sideband_low ? sb_be[3:0] : sb_be[7:4];
  wire [3:0] sideband_other_be = !sb_is_64 ? '0 : sideband_low ?
      sb_be[7:4] : sb_be[3:0];

  // Write that enables a byte without a register is refused, and an aborted
  // request must change nothing
  wire write_refused = !paired && sideband_other_be != '0;
  wire sideband_writes = sideband_accessed && sb_write && !write_refused;

  wire [3:0] write_be = bus_writes ? a_mask : sideband_writes ?
      sideband_word_be : '0;
  assign bits = {{8{write_be[3]}}, {8{write_be[2]}}, {8{write_be[1]}},
      {8{write_be[0]}}};
  assign to = bus_writes ? a_data : sideband_high ?
      sb_data[63:32] : sb_data[31:0];

  // Response holds the value at the time of the request
  logic read_pending, write_pending, pending_in_upper_half, pending_refused;
  logic [31:0] pending_defined_bits, pending_value;
  always_ff @(posedge clk) begin
    if (rst) {read_pending, write_pending} <= '0;
    else if (sb_valid && sb_ready) begin
      read_pending <= sideband_accessed && !sb_write && !write_refused &&
          sideband_word_be != '0;
      write_pending <= sideband_accessed && sb_write;
      {pending_in_upper_half, pending_refused} <= {sideband_high,
          write_refused};
      pending_defined_bits <= care & {{8{sideband_word_be[3]}},
          {8{sideband_word_be[2]}},
                           {8{sideband_word_be[1]}}, {8{sideband_word_be[0]}}};
      pending_value <= value;
    end else if (sb_resp_valid &&
        sb_resp_ready) {read_pending, write_pending} <= '0;
  end
  wire [31:0] resp_word = pending_in_upper_half ?
      sb_resp_data[63:32] : sb_resp_data[31:0];

  assert_register_word_bus_read_value: assert property (
      bus_reads |-> d_valid && (d_data & care) == (value & care)
  );

  assert_register_word_sideband_read_value: assert property (
      sb_resp_valid && read_pending |->
        !sb_resp_unsupported &&
        (resp_word & pending_defined_bits) ==
            (pending_value & pending_defined_bits)
  );

  assert_register_word_sideband_write_refusal_reported: assert property (
      sb_resp_valid && write_pending |-> sb_resp_unsupported == pending_refused
  );

  cover_register_word_read_after_write: cover property (
      bus_writes && a_mask != '0 ##1 bus_reads
  );

  cover_register_word_sideband_read: cover property (
      sb_resp_valid && read_pending && pending_defined_bits != '0
  );

  cover_register_word_read_after_sideband_write: cover property (
      sideband_writes && sideband_word_be != '0 ##[1:4] bus_reads
  );

endmodule
