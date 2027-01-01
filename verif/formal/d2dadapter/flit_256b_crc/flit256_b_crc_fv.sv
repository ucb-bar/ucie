// Checks both CRCs of a 256B flit against the shift register of the spec,
// computed from the received bytes with any stall between the beats

module flit256_b_crc_fv
  import verif_cfg_pkg::*;
  import spec_flit_crc_pkg::*;
#(
  localparam int FLIT_BYTES = 256,
  localparam int BEATS = FLIT_BYTES / N_BYTES,
  localparam int HALVES_PER_BEAT = N_BYTES > MESSAGE_BYTES ? 2 : 1,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1
) (
  input logic clk,
  input logic rst,
  input logic [8*N_BYTES-1:0] data,
  input logic accept,
  input logic [BEAT_W-1:0] beat,
  input logic latency_optimized,
  input logic [16*HALVES_PER_BEAT-1:0] crc,
  input logic [15:0] first_crc,
  input logic [HALVES_PER_BEAT-1:0] wrong,
  input logic first_wrong,
  input logic [15:0] first_part
);

  default disable iff (rst);

  /////////////////
  // Environment //
  /////////////////
  // The parent block drives the position in the flit and the format. A flit
  // whose Link has ended is dropped, and the next flit starts after it.
  logic [BEAT_W-1:0] due;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) due <= '0;
    else if (accept) due <= int'(beat) == BEATS - 1 ? '0 : beat + 1'b1;
    else due <= beat;
  end

  assume_flit_256b_crc_beat_in_order: assume property (
    beat == due || beat == '0);
  if (BEATS > 1) begin : g_many_beats
    assume_flit_256b_crc_format_stable_through_flit: assume property (
        ##1 beat != 0 |-> $stable(latency_optimized)
    );
  end

  /////////
  // CRC //
  /////////
  message_t first_half, second_half;
  crc_t sum_so_far, spec_first, spec_second, spec_first_passed;
  logic ends_first, ends_second;
  flit_crcs_model u_crcs (
    .clk, .data, .accept, .beat, .latency_optimized, .ends_first, .ends_second,
    .first(spec_first), .second(spec_second),
    .first_passed(spec_first_passed), .sum_so_far, .first_half, .second_half);

  for (genvar b = 0; b < 16; b++) begin : g_bit
    assert_flit_256b_crc_first_crc_matches_spec: assert property (
      ends_first |-> crc[b] == spec_first[b]);

    assert_flit_256b_crc_first_crc_held: assert property (
        int'(beat) * N_BYTES >= MESSAGE_BYTES || ends_second
        |-> first_crc[b] == spec_first_passed[b]
    );

    assert_flit_256b_crc_second_crc_matches_spec: assert property (
        ends_second |-> crc[16*(HALVES_PER_BEAT-1) + b] == spec_second[b]
    );
  end

  ///////////////
  // CRC check //
  ///////////////
  // The CRCs are at the end of each half in one kind of format and at the end
  // of the flit in the other
  assert_flit_256b_crc_wrong_first_crc_found_in_halves: assert property (
      ends_first && latency_optimized
      |-> wrong[0] == (first_half[8*126 +: 16] != crc[15:0])
  );

  assert_flit_256b_crc_wrong_first_crc_detected_standard: assert property (
      ends_second && !latency_optimized
      |-> first_wrong == (second_half[8*124 +: 16] != first_crc)
  );

  assert_flit_256b_crc_wrong_second_crc_detected: assert property (
      ends_second |-> wrong[HALVES_PER_BEAT-1] ==
        (second_half[8*126 +: 16] != crc[16*(HALVES_PER_BEAT-1) +: 16])
  );

  ////////////
  // Covers //
  ////////////
  for (genvar f = 0; f < 2; f++) begin : g_format
    cover_flit_256b_crc_good: cover property (
        ends_second && latency_optimized == f && !wrong[HALVES_PER_BEAT-1]
        && (f == 1 || !first_wrong) && crc != 0
    );

    cover_flit_256b_crc_bad: cover property (
        ends_second && latency_optimized == f && wrong[HALVES_PER_BEAT-1]
    );
  end
  if (BEATS > 1) begin : g_stall
    cover_flit_256b_crc_stalled: cover property (
      beat != 0 && !accept ##1 accept);
  end

  cover_flit_256b_crc_back_to_back: cover property (
    accept && ends_second ##1 accept);

  spec_flit_crc_props u_spec (
    .clk, .rst, .a(data[15:0]), .b(data[31:16]), .x(data[32]), .y(data[33]));

endmodule

bind Flit256BCrcView flit256_b_crc_fv u_fv (.*);
