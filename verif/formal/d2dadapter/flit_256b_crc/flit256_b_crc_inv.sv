// Proof helper for the partial CRC of a half that waits for its last beat

module flit256_b_crc_inv
  import verif_cfg_pkg::*;
  import spec_flit_crc_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic mid_half,
  input crc_t sum_so_far,
  input crc_t first_part
);

  default disable iff (rst);

  // Only a transfer shorter than a half leaves a partial CRC
  if (N_BYTES < MESSAGE_BYTES) begin : g_waits
    assert_flit_256b_crc_inv_first_crc_partial_matches: assert property (
        mid_half |-> first_part == sum_so_far
    );
  end

endmodule

bind Flit256BCrcView flit256_b_crc_inv u_inv (
  .clk, .rst, .mid_half(1'(beat)), .sum_so_far(u_fv.sum_so_far), .first_part);
