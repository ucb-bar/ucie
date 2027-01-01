// Reference model of both CRCs of a 256B flit, computed from its bytes on the
// Link by the spec's shift register. Each is valid with the last beat of its
// message.

module flit_crcs_model
  import verif_cfg_pkg::*;
  import spec_flit_crc_pkg::*;
#(
  localparam int BEATS = 256 / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1
) (
  input logic clk,
  input logic [8*N_BYTES-1:0] data,
  input logic accept,
  input logic [BEAT_W-1:0] beat,
  input logic latency_optimized,
  output logic ends_first,
  output logic ends_second,

  // CRCs of the first and second message, for the half of this beat
  output crc_t first,
  output crc_t second,

  // CRC of the first half, after it has passed
  output crc_t first_passed,
  output crc_t sum_so_far,
  output message_t first_half,
  output message_t second_half
);

  // Bytes of each message, which the spec gives for each format
  localparam int STANDARD_FIRST_MESSAGE = 128;
  localparam int STANDARD_SECOND_MESSAGE = 114;
  localparam int LATENCY_OPTIMIZED_MESSAGE = 126;

  // Half is one beat, part of a beat or two beats. With two beats, the CRC of
  // the first beat is registered and the CRC of the second is added to it.
  localparam int FIRST_END = BEATS == 1 ? 0 : MESSAGE_BYTES / N_BYTES - 1;
  if (N_BYTES < MESSAGE_BYTES) begin : g_two_beats
    crc_t start_sum;
    always_ff @(posedge clk) begin
      if (accept && !beat[0]) begin
        start_sum <= spec_crc(message_t'(data), bytes_from_to(0, N_BYTES));
      end
    end
    assign sum_so_far = start_sum;
    assign first_half = message_t'(data) << 8 * N_BYTES;
    assign second_half = first_half;
  end else begin : g_one_beat
    assign sum_so_far = '0;
    assign first_half = data[0 +: MESSAGE_BITS];
    assign second_half = data[8*N_BYTES-1 -: MESSAGE_BITS];
  end

  pairs_t first_message, second_message;
  assign first_message = latency_optimized ?
    bytes_from_to(0, LATENCY_OPTIMIZED_MESSAGE) :
    bytes_from_to(0, STANDARD_FIRST_MESSAGE);
  assign second_message = latency_optimized ?
    bytes_from_to(0, LATENCY_OPTIMIZED_MESSAGE) :
    bytes_from_to(0, STANDARD_SECOND_MESSAGE);
  assign first = sum_so_far ^ spec_crc(first_half, first_message);
  assign second = sum_so_far ^ spec_crc(second_half, second_message);

  assign ends_first = int'(beat) == FIRST_END;
  assign ends_second = int'(beat) == BEATS - 1;

  if (BEATS == 1) begin : g_same_beat
    assign first_passed = first;
  end else begin : g_passed
    crc_t passed;
    always_ff @(posedge clk) if (accept && ends_first) passed <= first;
    assign first_passed = passed;
  end

endmodule
