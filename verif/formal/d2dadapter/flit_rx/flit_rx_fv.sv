// Checks the reception of flits from RDI. Every beat is on FDI in the same
// cycle, and the verdict on each flit is that of the spec.

module flit_rx_fv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
  import spec_flit_crc_pkg::*;
  import spec_retry_pkg::*;
#(
  localparam int BEATS = FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1,
  localparam int HALVES_PER_BEAT = N_BYTES > HALF_BYTES ? 2 : 1
) (
  input logic clk,
  input logic rst,
  input format_t format,
  input logic open,
  input logic over,
  input logic busy,
  input logic busy_next,
  input logic rdi_valid,
  input logic [8*N_BYTES-1:0] rdi_data,
  input logic rdi_error,
  input logic fdi_valid,
  input logic [8*N_BYTES-1:0] fdi_data,
  input logic fdi_error,
  input logic flit_cancel,
  input logic flit_end,
  input logic flit_drop,
  input logic flit_error,
  input logic retry_on,
  input logic number_rst,
  input logic epoch,
  input logic record_valid,
  input logic record_bits_hasAck,
  input logic record_bits_isNak,
  input number_t record_bits_number,
  input number_t record_bits_good,
  input logic record_bits_nak,
  input logic record_bits_ackDue,
  input logic record_bits_inStep,
  input logic record_bits_epoch,
  input logic crc_error,
  input logic lost_place,
  input logic bad_number
);

  default disable iff (rst);

  logic raw;
  assign raw = format == '0;

  // Position in the flit, from the beats on FDI so far
  logic [BEAT_W-1:0] place;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) place <= '0;
    else if (fdi_valid && !raw) begin
      place <= int'(place) == BEATS - 1 ? '0 : place + 1'b1;
    end
  end
  logic in_flit;
  assign in_flit = place != 0;

  /////////////////
  // Environment //
  /////////////////
  // Rules for the gate. It stays shut long enough to end a flit, and the format
  // is stable while a flit is in progress.
  assume_flit_rx_no_fill_with_gate_open: assume property (over |-> !open);

  assume_flit_rx_opens_only_between_flits: assume property ($rose(open) |-> !in_flit);

  assume_flit_rx_format_built: assume property (is_format_built(format, FORMATS));

  assume_flit_rx_format_stable_while_open_or_busy: assume property (
      ##1 !$stable(format) |-> !open && !busy
  );

  assume_flit_rx_retry_stable_while_open_or_busy: assume property (
      ##1 !$stable(retry_on) |-> !open && !busy
  );

  assume_flit_rx_raw_has_no_retry: assume property (raw |-> !retry_on);

  // New Link starts with every gate shut. The pulse that cancels the last
  // flit may still wait for its edge.
  assume_flit_rx_shut_during_number_reset: assume property (
      @(posedge clk) disable iff (1'b0) number_rst |-> !open && !in_flit
  );

  // The gate resets the path again with each Retrain. In LinkError this can cut
  // a flit.
  assume_flit_rx_shut_in_reset: assume property (
      @(posedge clk) disable iff (1'b0) rst |-> !open
  );

  ///////////
  // Beats //
  ///////////
  // The Physical Layer may leave gaps of any length within a flit, so a word is
  // certainly missing only once all words have ended
  logic [3:0] over_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) over_for <= '0;
    else if (!over || rdi_valid) over_for <= '0;
    else if (over_for != '1) over_for <= over_for + 1'b1;
  end

  // After an error no word counts until the Link was taken down
  logic lost, word, gives_up;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) lost <= 1'b0;
    else if (flit_error || lost_place || gives_up) lost <= 1'b1;
  end
  assign gives_up = in_flit && !lost && !rdi_valid && over;

  // Flit that has started is received to its end, even if the gate shuts
  assign word = (open || in_flit) && rdi_valid && !lost;

  assert_flit_rx_same_cycle: assert property (
      word |-> fdi_valid && fdi_data == rdi_data
  );

  // The rest of a flit that ends early is filled without a gap
  if (BEATS > 1) begin : g_made_up
    assert_flit_rx_cut_flit_filled_to_its_end: assert property (
        in_flit && (lost || gives_up) |-> fdi_valid
    );

    assert_flit_rx_filled_flit_dropped: assert property (
        flit_end && !word |-> flit_drop
    );
  end

  assert_flit_rx_output_only_from_input_or_fill: assert property (
      fdi_valid |-> word || in_flit && (lost || gives_up)
  );

  assert_flit_rx_error_same_cycle: assert property (
      fdi_error == ((open || in_flit) && rdi_error && !lost)
  );

  ////////////////////
  // Reference flit //
  ////////////////////
  // The header in the beat that holds it, and stored after that beat
  logic [15:0] header, header_now, header_passed;
  logic header_here;
  always_comb begin
    header_here = 1'b0;
    header_now = '0;
    for (int f = END_HEADER; f <= LAT_OPT_OPTIONAL; f++) begin
      if (format[f] && int'(place) == header_byte(f) / N_BYTES) begin
        header_here = 1'b1;
        header_now = rdi_data[8 * (header_byte(f) % N_BYTES) +: 16];
      end
    end
  end
  always_ff @(posedge clk) begin
    if (word && header_here) header_passed <= header_now;
  end
  assign header = header_here ? header_now : header_passed;

  logic ends_first, ends_second;
  crc_t first, second, first_passed, sum_so_far;
  message_t first_half, second_half;
  flit_crcs_model u_crcs (
    .clk, .data(rdi_data), .accept(fdi_valid && !raw), .beat(place),
    .latency_optimized(halves_alone(format)), .ends_first, .ends_second,
    .first, .second, .first_passed, .sum_so_far, .first_half, .second_half);

  logic first_crc_wrong, flit_crcs_wrong, ends, crc_wrong, bad;
  assign first_crc_wrong = first_half[8*126 +: 16] != first;
  assign flit_crcs_wrong = second_half[8*126 +: 16] != second ||
    !halves_alone(format) && second_half[8*124 +: 16] != first_passed;
  assign ends = !raw && (ends_second || halves_alone(format) && ends_first);
  assign crc_wrong = ends_second && flit_crcs_wrong ||
    halves_alone(format) && ends_first && first_crc_wrong;
  assign bad = crc_wrong || is_undefined(header) ||
    retry_on && command_of(header) == NO_COMMAND;

  /////////////
  // Verdict //
  /////////////
  assert_flit_rx_flit_end_at_last_beat: assert property (flit_end == (fdi_valid && ends));

  // Bad flit is always dropped, and so is one with filler bytes
  assert_flit_rx_wrong_crc_dropped: assert property (
      word && ends && bad |-> flit_drop
  );

  assert_flit_rx_rdi_error_dropped: assert property (
      flit_end && fdi_error |-> flit_drop
  );

  assert_flit_rx_nop_dropped: assert property (
      word && ends && is_nop(header) |-> flit_drop
  );

  // Good flit is never dropped
  assert_flit_rx_good_flit_not_dropped: assert property (
      !retry_on && word && ends && !bad && !fdi_error && !is_nop(header) |->
      !flit_drop
  );

  assert_flit_rx_drop_only_at_end: assert property (flit_drop |-> flit_end);

  // `pl_flit_cancel` is a pulse in the cycle after the last beat, with the same
  // verdict as the early one on the edge before
  assert_flit_rx_cancel_one_cycle_after_drop: assert property (
      ##1 flit_cancel == $past(flit_drop)
  );

  ///////////
  // Error //
  ///////////
  assert_flit_rx_flit_error_matches_reference: assert property (
      flit_error ==
      (!raw && !retry_on && (fdi_error || word && ends && bad))
  );

  assert_flit_rx_no_flit_error_in_raw: assert property (raw && !lost |-> !flit_error);

  ///////////
  // Retry //
  ///////////
  // A flit counts once it has ended. One with a wrong first half, a framing
  // error or filler bytes isn't valid.
  logic part_bad, flit_ends, flit_valid;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) part_bad <= 1'b0;
    else if (fdi_valid && !raw) begin
      part_bad <= !ends_second &&
        (part_bad || !word || fdi_error || ends && bad);
    end
  end
  assign flit_ends = retry_on && fdi_valid && !raw && ends_second;
  assign flit_valid = word && !fdi_error && !bad && !part_bad;

  logic takes, nak_next, in_step_next, is_duplicate, nak_scheduled, in_step;
  number_t expected, expected_next, count;
  retry_receive_model u_rules (
    .clk, .number_rst, .active_rst(rst), .flit_ends, .is_valid(flit_valid),
    .is_nop(is_nop(header)), .command(command_of(header)),
    .number(number_of(header)), .takes, .nak_next, .in_step_next,
    .is_duplicate, .expected, .expected_next, .nak_scheduled, .count,
    .in_step);

  // Protocol Layer receives each payload flit once and in order. If only
  // the second half of a flit was bad, the first half was already delivered, so
  // it isn't delivered again with the retransmitted flit.
  logic has_first;
  always_ff @(posedge clk or posedge number_rst) begin
    if (number_rst) has_first <= 1'b0;
    else if (retry_on && flit_end) begin
      if (ends_second) has_first <= has_first && flit_drop;
      else if (!flit_drop) has_first <= 1'b1;
    end
  end

  assert_flit_rx_flit_dropped_unless_taken: assert property (
      flit_ends |-> flit_drop == !takes
  );
  logic would_take;

  // Both receiver models have the same state
  logic models_agree;
  if (BEATS > 1) begin : g_first_half
    // First half is checked before the second half has arrived
    logic unused_nak, unused_step, unused_duplicate, first_nak, first_in_step;
    number_t first_expected, unused_next, first_count;
    assign models_agree = first_nak == nak_scheduled &&
      first_in_step == in_step && first_expected == expected &&
      first_count == count;
    retry_receive_model u_first (
      .clk, .number_rst, .active_rst(rst), .flit_ends(flit_ends),
      .is_valid(flit_ends ? flit_valid : 1'b1), .is_nop(is_nop(header)),
      .command(command_of(header)), .number(number_of(header)),
      .takes(would_take), .nak_next(unused_nak), .in_step_next(unused_step),
      .is_duplicate(unused_duplicate), .expected(first_expected),
      .expected_next(unused_next), .nak_scheduled(first_nak),
      .count(first_count), .in_step(first_in_step));

    assert_flit_rx_first_half_verdict: assert property (
        retry_on && flit_end && !ends_second |->
        flit_drop == !(word && !fdi_error && !bad && would_take && !has_first)
    );

    // Second half is delivered only if the first half was delivered
    assert_flit_rx_second_half_only_after_first: assert property (
        retry_on && halves_alone(format) && flit_ends && !flit_drop |->
        has_first
    );

    cover_flit_rx_first_half_once: cover property (
        retry_on && flit_end && !ends_second && word && !bad && would_take &&
        has_first ##[1:$] flit_ends && !flit_drop
    );
  end else
    assign {would_take, models_agree} = 2'b01;

  // Each flit is reported to the transmit side on the edge that ends it
  assert_flit_rx_record: assert property (record_valid == flit_ends);

  assert_flit_rx_record_receiver_state_matches: assert property (
      record_valid |-> record_bits_good == previous(expected_next) &&
      record_bits_nak == nak_next && record_bits_inStep == in_step_next &&
      record_bits_ackDue == (takes || is_duplicate) &&
      record_bits_epoch == epoch
  );

  // Number 0 is no Ack, and before an explicit number no Ack counts
  assert_flit_rx_record_ack: assert property (
      record_valid |-> record_bits_hasAck == (flit_valid && in_step &&
        command_of(header) inside {ACK, NAK} && number_of(header) != 0)
  );

  assert_flit_rx_record_number: assert property (
      record_valid && record_bits_hasAck |->
      record_bits_number == number_of(header) &&
      record_bits_isNak == (command_of(header) == NAK)
  );

  // Error reports
  assert_flit_rx_crc_error: assert property (
      crc_error == (retry_on && !raw && word && ends && crc_wrong)
  );

  assert_flit_rx_lost_beat_reported: assert property (
      lost_place == (retry_on && !raw && fdi_error)
  );

  assert_flit_rx_bad_number: assert property (
      bad_number == (flit_ends && flit_valid && !is_nop(header) &&
        command_of(header) == EXPLICIT && number_of(header) == 0)
  );

  cover_flit_rx_nak_by_crc: cover property (
      flit_ends && in_step && crc_wrong && !nak_scheduled ##1 nak_scheduled
  );

  cover_flit_rx_nak_by_gap: cover property (
      flit_ends && flit_valid && !nak_scheduled ##1 nak_scheduled
  );

  cover_flit_rx_requested_flit_received: cover property (
      nak_scheduled && flit_ends && takes
  );

  cover_flit_rx_nak_ends_by_nop: cover property (
      nak_scheduled && flit_ends && !takes ##1 !nak_scheduled && !number_rst
  );

  cover_flit_rx_duplicate: cover property (flit_ends && is_duplicate);

  cover_flit_rx_number_wraps: cover property (
      flit_ends && takes && expected == 8'd1 && in_step
  );

  //////////
  // Busy //
  //////////
  assert_flit_rx_busy_during_flit_or_cancel: assert property (busy == (in_flit || flit_cancel));

  assert_flit_rx_busy_next_is_next_busy: assert property (##1 busy == $past(busy_next));

  // After the last word the flit ends within a few edges
  assert_flit_rx_shut_in_time: assert property (
      over_for >= 4'(BEATS) |-> !busy
  );

  ////////////
  // Covers //
  ////////////
  for (genvar f = END_HEADER; f <= LAT_OPT_OPTIONAL; f++) begin : g_format
    if (FORMATS[f]) begin : g_built
      cover_flit_rx_good_in_a_row: cover property (
          format[f] && word && ends_second && !flit_drop ##1 word
      );

      cover_flit_rx_bad: cover property (
          format[f] && word && ends_second && crc_wrong && !lost
      );
    end
  end

  cover_flit_rx_nop: cover property (
      word && ends_second && !raw && is_nop(header) && !bad
  );

  cover_flit_rx_undefined: cover property (
      word && ends && !crc_wrong && is_undefined(header)
  );
  if (BEATS > 1) begin : g_many_beats
    cover_flit_rx_error_in_flit: cover property (
        in_flit && flit_error ##[1:$] flit_cancel
    );

    cover_flit_rx_closes_in_flit: cover property (
        in_flit && !lost && over ##[1:$] flit_cancel ##1 !busy
    );

    cover_flit_rx_flit_ends_behind_gate: cover property (
        in_flit && !open ##1 word && ends_second && !flit_drop
    );

    cover_flit_rx_long_gap_in_flit: cover property (
        in_flit && !open && !rdi_valid [*9] ##1
        word && ends_second && !flit_drop
    );
  end

  cover_flit_rx_raw: cover property (raw && word ##1 word);

endmodule

bind FlitRxView flit_rx_fv u_fv (.*);
