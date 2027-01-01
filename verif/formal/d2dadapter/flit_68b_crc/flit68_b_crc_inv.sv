// Proof helpers for the partial CRC of a flit that waits for the next beat

module flit68_b_crc_inv
  import verif_cfg_pkg::*;
  import spec_flit_crc_pkg::*;
#(
  localparam int SLOT_BYTES = 4,
  localparam int MESSAGE = 66,
  localparam int SLOT_W = $clog2(N_BYTES / SLOT_BYTES)
) (
  input logic clk,
  input logic rst,
  input logic seen,
  input logic [SLOT_W-1:0] started,
  input logic [N_BYTES-1:0][7:0] last_beat,
  input logic [N_BYTES-1:0][7:0] data,
  input crc_t start_part,
  input crc_t kept
);

  default disable iff (rst);

  pairs_t from_start;
  always_comb begin
    from_start = '0;
    for (int i = 0; i < N_BYTES; i += 2) begin
      from_start[i/2] = SLOT_W'(i / SLOT_BYTES) >= started;
    end
  end
  crc_t part;
  assign part = spec_crc(message_t'(last_beat), from_start);
  for (genvar b = 0; b < CRC_BITS; b++) begin : g_bit
    assert_flit_68b_crc_inv_start_crc_part_matches: assert property (
      seen |-> start_part[b] == part[b]);
  end

  // The same for a flit at the start of a beat, with its CRC split into the
  // parts of the last beat and of this one
  crc_t whole, rest, all_of_it;
  message_t both;
  assign both = {data, last_beat};
  assign whole = spec_crc(message_t'(last_beat), bytes_from_to(0, N_BYTES));
  assign rest = spec_crc(both, bytes_from_to(N_BYTES, MESSAGE));
  assign all_of_it = spec_crc(both, bytes_from_to(0, MESSAGE));
  for (genvar b = 0; b < CRC_BITS; b++) begin : g_first
    assert_flit_68b_crc_inv_previous_crc_part_matches: assert property (
      seen |-> kept[b] == whole[b]);

    assert_flit_68b_crc_inv_split_crc_matches_whole: assert property (
      all_of_it[b] == whole[b] ^ rest[b]);
  end

endmodule

bind Flit68BCrcView flit68_b_crc_inv u_inv (
  .clk, .rst, .seen(u_fv.seen), .started(u_fv.started),
  .last_beat(u_fv.last_beat), .data, .start_part, .kept(dut.before_0));
