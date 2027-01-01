// Checks the flits on RDI against the byte maps of the spec, and that each beat
// is sent in the cycle in which FDI offers it. With Retry the flits of a replay
// and the NOPs of the Adapter alternate with those of FDI.

module flit_tx_fv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
  import spec_flit_crc_pkg::*;
  import spec_retry_pkg::*;
#(
  localparam int BEATS = FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1
) (
  input logic clk,
  input logic rst,
  input format_t format,
  input logic open,
  input logic sink,
  input logic busy,
  input logic fdi_irdy,
  input logic fdi_valid,
  input logic [8*N_BYTES-1:0] fdi_data,
  input logic fdi_trdy,
  input logic rdi_irdy,
  input logic rdi_valid,
  input logic [8*N_BYTES-1:0] rdi_data,
  input logic rdi_trdy,
  input logic retry_on,
  input logic retry_run,
  input logic [2:0] retry_may,
  input logic [1:0] payload_command,
  input number_t payload_number,
  input logic [1:0] replay_command,
  input number_t replay_number,
  input logic [1:0] nop_command,
  input number_t nop_number,
  input logic [8*N_BYTES-1:0] row,
  input logic row_bad,
  input logic starts,
  input logic [2:0] start_kind,
  input logic under_way,
  input logic beat_taken,
  input logic [2:0] beat_kind,
  input logic [BEAT_W-1:0] beat_place,
  input logic [8*N_BYTES-1:0] beat_data,
  input logic [2:0] flip,
  input logic flip_free,
  input logic flit_done
);

  default disable iff (rst);

  logic raw, fdi_offer, fdi_beat, rdi_offer, rdi_beat;
  assign raw = format == '0;
  assign fdi_offer = fdi_irdy && fdi_valid;
  assign fdi_beat = fdi_offer && fdi_trdy;
  assign rdi_offer = rdi_irdy && rdi_valid;
  assign rdi_beat = rdi_offer && rdi_trdy;

  // Bit positions of the flit kinds
  localparam int PAYLOAD = 0, REPLAY = 1, NOP = 2;

  // Offer that RDI has sampled and that can't be withdrawn
  logic waits, in_flit;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) waits <= 1'b0;
    else waits <= rdi_offer && !rdi_trdy;
  end

  // Kind of the flit. A replay has priority, and a NOP is sent only without
  // payload.
  logic [2:0] kind, kind_picked, kind_held;
  logic is_ours;
  always_comb begin
    kind_picked = '0;
    if (retry_may[REPLAY]) kind_picked[REPLAY] = 1'b1;
    else if (retry_may[PAYLOAD] && (fdi_offer || !retry_may[NOP])) begin
      kind_picked[PAYLOAD] = 1'b1;
    end else if (retry_may[NOP]) kind_picked[NOP] = 1'b1;
  end
  always_ff @(posedge clk) if (!in_flit && !waits) kind_held <= kind_picked;
  assign kind = !raw && (in_flit || waits) ? kind_held : kind_picked;
  assign is_ours = !kind[PAYLOAD];

  // Position in the flit, from the beats sent so far. It restarts if the
  // Protocol Layer drops a flit as its Link ends.
  logic [BEAT_W-1:0] place;
  logic taken;
  assign taken = rdi_beat || sink && in_flit && fdi_beat;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) place <= '0;
    else if (taken && !raw) begin
      place <= int'(place) == BEATS - 1 ? '0 : place + 1'b1;
    end else if (sink) place <= '0;
  end
  assign in_flit = place != 0;

  /////////////////
  // Environment //
  /////////////////
  assume_flit_tx_format_built: assume property (
      open || sink || busy |-> is_format_built(format, FORMATS)
  );

  assume_flit_tx_format_stable_while_open_or_busy: assume property (
      ##1 !$stable(format) |-> !open && $past(!open && !busy)
  );

  // Rules for the Protocol Layer. An offer that RDI has sampled is kept, and a
  // flit has no gap, unless the Link has ended.
  wire seen_offer = rdi_offer && !rdi_trdy && kind[PAYLOAD];

  assume_flit_tx_offer_holds: assume property (
      seen_offer |=> fdi_offer || sink
  );
  if (BEATS > 1) begin : g_flit_beats
    assume_flit_tx_offer_held_through_flit: assume property (
        in_flit && kind[PAYLOAD] |-> fdi_offer || sink
    );

    // Link that has ended doesn't return in the middle of a flit
    assume_flit_tx_sink_held_through_flit: assume property (
        sink && in_flit |=> sink || !in_flit
    );

    assert_flit_tx_offer_held_through_flit: assert property (in_flit |-> rdi_offer || sink);
  end

  // Data of an offer is stable too, from FDI and from the retry buffer
  assume_flit_tx_data_holds: assume property (
      seen_offer |=> $stable(fdi_data) || sink
  );

  assume_flit_tx_replay_row_stable_until_accepted: assume property (
      rdi_offer && !rdi_trdy && kind[REPLAY] |=>
      $stable(row) && $stable(row_bad)
  );

  assume_flit_tx_payload_always_allowed_without_retry: assume property (
      !retry_on |-> retry_may == 3'b001 && retry_run == open
  );

  assume_flit_tx_new_flits_allowed_only_while_open: assume property (retry_run |-> open);

  assume_flit_tx_raw_has_no_retry: assume property (raw |-> !retry_on);

  assume_flit_tx_retry_stable_while_open_or_busy: assume property (
      ##1 !$stable(retry_on) |-> !open && $past(!open && !busy)
  );

  // crc_injection proves that the mask is stable while a flit is in progress
  assume_flit_tx_injection_stable_in_flit: assume property (!flip_free |=> $stable(flip));

  // RDI accepts every offer eventually, or the Link ends
  assume_flit_tx_rdi_fair: assume property (s_eventually rdi_trdy || sink);

  /////////////
  // Latency //
  /////////////
  logic alive;
  assign alive = (retry_run || !raw && (in_flit || waits)) && !(sink && !raw);

  assert_flit_tx_payload_offered_in_same_cycle: assert property (
      alive && kind[PAYLOAD] |->
      rdi_irdy == fdi_irdy && rdi_valid == fdi_valid
  );

  assert_flit_tx_adapter_flit_offered_at_once: assert property (
      alive && is_ours |-> rdi_irdy == (kind != 0) && rdi_valid == (kind != 0)
  );

  // `pl_trdy` shows only whether payload could be sent, as it can't depend on
  // an offer
  assert_flit_tx_trdy_same_cycle: assert property (
      alive && !sink |-> fdi_trdy == (rdi_trdy &&
        (in_flit || waits ? kind_held[PAYLOAD] || raw && retry_may[PAYLOAD] :
         retry_may[PAYLOAD] && !retry_may[REPLAY]))
  );

  // Beat is accepted from FDI exactly when it is sent on RDI, so none is lost
  // or repeated
  assert_flit_tx_fdi_beat_equals_rdi_payload_beat: assert property (
      !sink |-> fdi_beat == (rdi_beat && kind[PAYLOAD])
  );

  /////////////////////
  // Flit boundaries //
  /////////////////////
  assert_flit_tx_new_flit_only_while_open: assert property (
      rdi_offer && !in_flit && !waits |-> retry_run
  );

  assert_flit_tx_offer_holds: assert property (
      rdi_offer && !rdi_trdy |=>
      rdi_offer && $stable(rdi_data) || sink || raw
  );

  // With the gate shut no beat is sent, and no flit is incomplete
  assert_flit_tx_no_output_while_shut: assert property (
      !open && !busy |-> !rdi_irdy && !rdi_valid && !in_flit
  );

  assert_flit_tx_shut_held_until_opened: assert property (!open && !busy |=> open || !busy);

  assert_flit_tx_busy_after_open: assert property (open |=> busy);

  assert_flit_tx_shut_in_time: assert property (
      !open |-> s_eventually (open || !busy)
  );

  //////////
  // Sink //
  //////////
  assert_flit_tx_sink_accepts_rest_of_flit: assert property (
      sink && !raw |-> !rdi_irdy && !rdi_valid &&
      fdi_trdy == (in_flit && kind_held[PAYLOAD])
  );

  assert_flit_tx_sink_accepts_raw: assert property (sink && raw |-> fdi_trdy);

  ///////////
  // Bytes //
  ///////////
  // Expected value of each byte except those of the CRCs. The numbers are those
  // of the cycle in which the flit was first offered.
  logic [1:0] command, command_picked, command_held;
  number_t number, number_picked, number_held;
  always_comb begin
    if (kind_picked[REPLAY]) begin
      {command_picked, number_picked} = {replay_command, replay_number};
    end else if (kind_picked[NOP]) begin
      {command_picked, number_picked} = {nop_command, nop_number};
    end else begin
      {command_picked, number_picked} = {payload_command, payload_number};
    end
  end
  always_ff @(posedge clk) begin
    if (!in_flit && !waits) begin
      {command_held, number_held} <= {command_picked, number_picked};
    end
  end
  assign {command, number} = in_flit || waits ?
    {command_held, number_held} : {command_picked, number_picked};

  // All bytes of a NOP are 0, and a replay has the bytes that FDI sent before
  logic [8*N_BYTES-1:0] source, expected, crc_bytes;
  assign source = kind[NOP] ? '0 : kind[REPLAY] ? row : fdi_data;
  always_comb begin
    logic [15:0] header;
    expected = source;
    crc_bytes = '0;
    for (int f = END_HEADER; f <= LAT_OPT_OPTIONAL; f++) begin
      for (int n = 0; n < BEATS; n++) begin
        for (int i = 0; i < N_BYTES; i++) begin
          if (format[f] && int'(place) == n) begin
            header = retry_on ?
              retry_header(source[8*i +: 8], command, number) :
              header_sent(source[8*i +: 8]);
            if (n * N_BYTES + i == header_byte(f)) begin
              expected[8*i +: 8] = header[7:0];
            end
            if (n * N_BYTES + i == header_byte(f) + 1) begin
              expected[8*i +: 8] = header[15:8];
            end
            if (is_reserved(f, n * N_BYTES + i)) expected[8*i +: 8] = '0;
            if (is_crc(f, n * N_BYTES + i)) crc_bytes[8*i +: 8] = '1;
          end
        end
      end
    end
  end

  assert_flit_tx_raw_data: assert property (raw |-> rdi_data == fdi_data);
  for (genvar i = 0; i < N_BYTES; i++) begin : g_byte
    assert_flit_tx_bytes_match_reference: assert property (
        rdi_valid && !raw |-> crc_bytes[8*i] ||
        rdi_data[8*i +: 8] == expected[8*i +: 8]
    );
  end

  //////////
  // CRCs //
  //////////
  // Computed from the bytes on RDI
  logic ends_first, ends_second;
  crc_t first, second, first_passed, sum_so_far;
  message_t first_half, second_half;
  flit_crcs_model u_crcs (
    .clk, .data(rdi_data), .accept(taken && !raw), .beat(place),
    .latency_optimized(halves_alone(format)), .ends_first, .ends_second,
    .first, .second, .first_passed, .sum_so_far, .first_half, .second_half);

  // Half with a row that was corrupted in the buffer must not look valid to
  // the remote
  logic [1:0] broken, broken_before;
  always_comb begin
    broken = broken_before;
    if (kind[REPLAY] && row_bad) begin
      if (BEATS == 1) broken = '1;
      else broken[int'(place) >= BEATS / 2] = 1'b1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) broken_before <= '0;
    else if (sink || taken && int'(place) == BEATS - 1) broken_before <= '0;
    else if (taken) broken_before <= broken;
  end

  // Software can request inverted bits in the first CRC. A CRC that is already
  // inverted for a corrupted row isn't changed further.
  crc_t wrong_first, wrong_second;
  assign wrong_first = broken[0] ? '1 : crc_t'(flip);
  assign wrong_second = broken[1] ? '1 : '0;
  for (genvar b = 0; b < CRC_BITS; b++) begin : g_crc_bit
    assert_flit_tx_first_crc_in_one_half_flits: assert property (
        rdi_valid && halves_alone(format) && ends_first |->
        first_half[8*126 + b] == first[b] ^ wrong_first[b]
    );

    assert_flit_tx_first_crc: assert property (
        rdi_valid && !raw && !halves_alone(format) && ends_second |->
        second_half[8*124 + b] == first_passed[b] ^ wrong_first[b]
    );

    assert_flit_tx_second_crc: assert property (
        rdi_valid && !raw && ends_second |->
        second_half[8*126 + b] == second[b] ^ wrong_second[b]
    );
  end

  assert_flit_tx_parity_error_inverts_first_crc_in_one_beat: assert property (
      rdi_valid && halves_alone(format) && ends_first && broken[0] |->
      first_half[8*126 +: 16] != first
  );

  assert_flit_tx_parity_error_inverts_first_crc: assert property (
      rdi_valid && !raw && !halves_alone(format) && ends_second && broken[0] |->
      second_half[8*124 +: 16] != first_passed
  );

  assert_flit_tx_parity_error_inverts_second_crc: assert property (
      rdi_valid && !raw && ends_second && broken[1] |->
      second_half[8*126 +: 16] != second
  );

  /////////////////////
  // Retry interface //
  /////////////////////
  assert_flit_tx_starts_matches_reference: assert property (
      starts == (!raw && rdi_offer && !in_flit && !waits)
  );

  assert_flit_tx_start_kind: assert property (starts |-> start_kind == kind_picked);

  assert_flit_tx_under_way_matches_reference: assert property (
      !raw && !sink |-> under_way == (in_flit || waits)
  );

  assert_flit_tx_accepted_beat_matches_reference: assert property (beat_taken == (!raw && taken));

  assert_flit_tx_accepted_kind_matches: assert property (
      beat_taken |-> beat_kind == kind && beat_place == place &&
      beat_data == fdi_data
  );

  ///////////////////////////////////
  // CRC error injection interface //
  ///////////////////////////////////
  assert_flit_tx_flit_done_matches_last_beat: assert property (
      flit_done == (!raw && rdi_beat && int'(place) == BEATS - 1)
  );

  assert_flit_tx_injection_allowed_only_between_flits: assert property (
      flip_free |=> raw || !in_flit && !waits
  );

  assert_flit_tx_injection_allowed_when_idle: assert property (
      !raw && !in_flit && !rdi_offer || flit_done |-> flip_free
  );

  ////////////
  // Covers //
  ////////////
  for (genvar f = END_HEADER; f <= LAT_OPT_OPTIONAL; f++) begin : g_format
    if (FORMATS[f]) begin : g_built
      cover_flit_tx_flits_in_a_row: cover property (
          format[f] && ends_second && rdi_beat ##1 rdi_beat
      );

      cover_flit_tx_nonzero_crc: cover property (
          format[f] && ends_second && rdi_beat && second != 0
      );
    end
  end

  cover_flit_tx_waits_to_open: cover property (
      !raw && fdi_offer && !open && !busy ##1 retry_run ##1 rdi_beat
  );
  if (BEATS > 1) begin : g_many_beats
    cover_flit_tx_shuts_in_flit: cover property (
        in_flit && $fell(open) ##[1:$] !open && !busy
    );

    cover_flit_tx_sink_in_flit: cover property (
        in_flit && $rose(sink) && fdi_beat ##[1:$] !open && !busy
    );

    cover_flit_tx_flit_dropped_by_sink: cover property (
        in_flit && sink && !fdi_offer ##1 !in_flit
    );
  end

  cover_flit_tx_replay_behind_nop: cover property (
      rdi_beat && kind[NOP] && ends_second ##1 rdi_beat && kind[REPLAY]
  );

  cover_flit_tx_payload_behind_replay: cover property (
      rdi_beat && kind[REPLAY] && ends_second ##1 rdi_beat && kind[PAYLOAD]
  );

  // In a flit of one beat either both halves are corrupted or none
  if (BEATS > 1) begin : g_two_halves
    cover_flit_tx_broken_row: cover property (
        rdi_beat && ends_second && broken == 2'b10
    );
  end

  cover_flit_tx_one_flit_injected: cover property (
      flit_done && flip == 3'b111 ##1 flit_done [->1] ##0 flip == 0
  );

  cover_flit_tx_raw: cover property (raw && rdi_beat ##1 rdi_beat);

endmodule

bind FlitTxView flit_tx_fv u_fv (.*);
