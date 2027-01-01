// Checks what the transmit side of Retry sends, flit by flit, against the rules
// of the spec. A reference model tracks what was sent and acknowledged.

module retry_tx_fv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
  import spec_retry_pkg::*;
#(
  // 68B flit is accepted from FDI in one beat
  localparam int BEATS = IS_68B ? 1 : FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1,
  localparam int MAX_OUT =
    BUFFER_FLITS < MAX_UNACKNOWLEDGED ? BUFFER_FLITS : MAX_UNACKNOWLEDGED
) (
  input logic clk,
  input logic rst,
  input format_t format,
  input logic sink,
  input logic busy,
  input logic fdi_irdy,
  input logic fdi_valid,
  input logic [8*N_BYTES-1:0] fdi_data,
  input logic fdi_trdy,
  input logic rdi_irdy,
  input logic rdi_valid,
  input logic rdi_trdy,
  input logic open,
  input logic may_start,
  input logic payload_open,
  input logic epoch,
  input logic [7:0] settings_flitTime,
  input logic [11:0] settings_ignoreTime,
  input logic record_valid,
  input logic record_bits_hasAck,
  input logic record_bits_isNak,
  input number_t record_bits_number,
  input number_t record_bits_good,
  input logic record_bits_nak,
  input logic record_bits_ackDue,
  input logic record_bits_inStep,
  input logic record_bits_epoch,
  input logic quiet,
  input logic waits_for_ack,
  input logic events_timedOut,
  input logic events_outOfTries,
  input logic events_handshakeFailed,
  input logic events_badAck,
  input logic events_bufferError,
  input logic events_answered,
  input logic starts,
  input logic [2:0] start_kind,
  input logic [1:0] start_command,
  input number_t start_number,
  input logic beat_taken,
  input logic [2:0] beat_kind,
  input logic [BEAT_W-1:0] beat_place,
  input logic under_way,

  // Path has no place for a flit in this cycle, as its format requires
  input logic no_place,
  input logic in_stream,
  input logic chunk_ends,
  input logic [8*N_BYTES-1:0] row
);

  default disable iff (rst);

  logic is_payload, is_replay, is_nop, is_explicit;
  assign {is_nop, is_replay, is_payload} = start_kind;
  assign is_explicit = start_command == EXPLICIT;

  logic ends, payload_ends, replay_ends;
  assign ends = beat_taken && int'(beat_place) == BEATS - 1;
  assign payload_ends = ends && beat_kind[0];
  assign replay_ends = ends && beat_kind[1];

  // Time is counted in units of 256B, and with 68B flits a unit includes the
  // pauses
  wire chunk_out = IS_68B ? chunk_ends : ends;

  /////////////////
  // Environment //
  /////////////////
  // Settings and format are stable while a flit can be sent
  assume_retry_tx_flit_format_selected: assume property (
      open || busy |-> is_format_built(format, FORMATS) && format != '0
  );

  assume_retry_tx_format_stable_while_open_or_busy: assume property (
      ##1 !$stable(format) |-> !open && $past(!open && !busy)
  );

  assume_retry_tx_settings_stable_while_open_or_busy: assume property (
      ##1 !$stable({settings_flitTime, settings_ignoreTime}) |->
      !open && $past(!open && !busy)
  );

  assume_retry_tx_flit_time_not_zero: assume property (settings_flitTime >= 1);

  // Gate stays shut for a while, and the epoch changes in that time
  assume_retry_tx_opens_only_when_idle: assume property (
    $rose(open) |-> $past(!busy));

  assume_retry_tx_epoch_changes_only_when_shut: assume property (
    ##1 !$stable(epoch) |-> !open && !busy);

  // Rules for the Protocol Layer
  assume_retry_tx_offer_holds: assume property (
      rdi_irdy && rdi_valid && !rdi_trdy && beat_kind[0] |=>
      fdi_irdy && fdi_valid && $stable(fdi_data) || sink
  );
  if (BEATS > 1) begin : g_no_gap
    assume_retry_tx_payload_offer_held_through_flit: assume property (
        beat_place != 0 && beat_kind[0] |-> fdi_irdy && fdi_valid || sink
    );

    assume_retry_tx_sink_held_through_flit: assume property (
        sink && beat_place != 0 |=> sink || beat_place == 0
    );
  end

  // Records come from the local receive side, which never reports an Ack of
  // 0
  assume_retry_tx_record_number: assume property (
      record_valid && record_bits_hasAck |-> record_bits_number != 0
  );

  assume_retry_tx_record_good: assume property (
      record_valid |-> record_bits_good != 0
  );

  ///////////////////////////////////
  // Sent and acknowledged numbers //
  ///////////////////////////////////
  number_t next_n, acked, last_sent;
  int out_flits;
  assign last_sent = previous(next_n);
  assign out_flits = ahead(acked, last_sent);

  logic has_ack, valid_ack, got_ack, got_nak, progress;
  assign has_ack = record_valid && record_bits_hasAck;
  assign valid_ack = has_ack &&
    ahead(record_bits_number, last_sent) <= MAX_OUT &&
    ahead(acked, record_bits_number) <= MAX_OUT;
  assign got_ack = valid_ack && !record_bits_isNak;
  assign got_nak = valid_ack && record_bits_isNak;
  assign progress = valid_ack && record_bits_number != acked;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      next_n <= 8'd1;
      acked <= 8'd255;
    end else begin
      if (payload_ends) next_n <= plus(next_n, 1);
      if (valid_ack) acked <= record_bits_number;
    end
  end

  assert_retry_tx_unacknowledged_flits_bounded: assert property (
    out_flits <= MAX_OUT);

  assert_retry_tx_invalid_ack_reported: assert property (
      events_badAck == (has_ack && !valid_ack)
  );

  assert_retry_tx_answered_only_by_valid_ack: assert property (
    events_answered == valid_ack);

  assert_retry_tx_ack_wait_flag_matches_reference: assert property (
      ##1 waits_for_ack == $past(out_flits != 0)
  );

  // New payload has the next number, and the buffer has room for it
  assert_retry_tx_one_flit_kind_at_start: assert property (
    starts |-> $onehot(start_kind));

  assert_retry_tx_payload_has_room: assert property (
      starts && is_payload |-> out_flits < MAX_OUT
  );

  assert_retry_tx_payload_number: assert property (
      starts && is_payload && is_explicit |-> start_number == next_n
  );

  assert_retry_tx_payload_open: assert property (
      starts && is_payload |-> payload_open
  );

  // NOP carries the number of the last payload flit and uses no new number
  assert_retry_tx_nop_number: assert property (
      starts && is_nop && is_explicit |-> start_number == last_sent
  );

  assert_retry_tx_no_reserved_command: assert property (
      starts |-> start_command != NO_COMMAND
  );

  ////////////
  // Replay //
  ////////////
  logic timeout_due, starts_nak_replay, gives_up;
  logic scheduled, replaying, for_nak;
  number_t scheduled_from, replay_n;
  logic ignores;
  assign starts_nak_replay = got_nak && record_bits_number != last_sent &&
    !scheduled && !replaying && !ignores;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {scheduled, replaying, for_nak} <= '0;
      scheduled_from <= '0;
      replay_n <= 8'd1;
    end else begin
      if (starts_nak_replay) begin
        scheduled <= 1'b1;
        for_nak <= 1'b1;
        scheduled_from <= plus(record_bits_number, 1);
      end else if (timeout_due) begin
        scheduled <= 1'b1;
        for_nak <= 1'b0;
        scheduled_from <= plus(acked, 1);
      end else if (starts && is_replay ||
          got_ack && ahead(scheduled_from, record_bits_number) < MAX_OUT ||
          valid_ack && record_bits_number == last_sent) begin
        scheduled <= 1'b0;
      end

      if (replay_ends) begin
        replaying <= replay_n != last_sent;
        replay_n <= plus(replay_n, 1);
      end else if (starts && is_replay && !replaying) begin
        replaying <= 1'b1;
        replay_n <= plus(acked, 1);
      end
      if (starts && is_replay && !replaying && ends) begin
        replaying <= plus(acked, 1) != last_sent;
        replay_n <= plus(acked, 2);
      end
    end
  end

  logic after_explicit;

  assert_retry_tx_replay_only_scheduled: assert property (
      starts && is_replay |-> scheduled || replaying
  );

  // Replay starts with the oldest flit and an explicit number, and not
  // directly after another explicit number. A timeout clears `after_explicit`.
  assert_retry_tx_replay_starts_at_oldest_flit: assert property (
      starts && is_replay && !replaying |->
      is_explicit && start_number == plus(acked, 1) &&
      !after_explicit
  );

  assert_retry_tx_replay_in_order_without_gap: assert property (
      starts && replaying |->
      is_replay && (!is_explicit || start_number == replay_n)
  );

  assert_retry_tx_replay_before_new_payload: assert property (
      starts && scheduled |-> !is_payload
  );

  // Each replayed flit is the one from FDI, checked for any one flit
  number_t any_n;
  logic [BEAT_W-1:0] any_place;
  logic [$clog2(8*N_BYTES)-1:0] any_bit;

  assume_retry_tx_tracked_item_stable: assume property (
      ##1 $stable({any_n, any_place, any_bit})
  );

  assume_retry_tx_tracked_beat_in_range: assume property (
    int'(any_place) < BEATS);
  logic any_known, any_value;
  number_t replay_now;
  assign replay_now = replaying ? replay_n : plus(acked, 1);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) any_known <= 1'b0;
    else if (beat_taken && beat_kind[0] && next_n == any_n &&
        beat_place == any_place) begin
      any_known <= 1'b1;
      any_value <= fdi_data[any_bit];
    end
  end

  assert_retry_tx_replay_data: assert property (
      beat_taken && beat_kind[1] && replay_now == any_n &&
      beat_place == any_place && any_known |-> row[any_bit] == any_value
  );

  assert_retry_tx_only_sent_flits_replayed: assert property (
      beat_taken && beat_kind[1] && replay_now == any_n && any_n != 0 &&
      beat_place == any_place |-> any_known
  );

  // Row is stable while RDI hasn't accepted it
  assert_flit_tx_replay_row_stable_until_accepted: assert property (
      rdi_irdy && rdi_valid && !rdi_trdy && beat_kind[1] |=> $stable(row)
  );

  // Memory model keeps its content, so no row is reported as corrupted.
  // Checked for any one row.
  assert_retry_tx_no_buffer_error: assert property (
      replay_now == any_n && beat_place == any_place |-> !events_bufferError
  );

  /////////////////
  // Ack timeout //
  /////////////////
  // The count rises with each 256B that are sent, and with every Flit Time that
  // has passed since the last of them. This is the literal text of the spec, so
  // a flit that takes longer than a Flit Time counts for both.
  logic [8:0] silent;
  logic [15:0] since_sent, last_flit_time;
  wire quiet_time =
    16'(since_sent + 16'd1 - last_flit_time) == 16'(settings_flitTime);
  assign timeout_due = open && !record_valid && !scheduled && !replaying &&
    out_flits != 0 && int'(silent) >= TIMEOUT_FLITS;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      silent <= '0;
      since_sent <= '0;
      last_flit_time <= '0;
    end else begin
      if (chunk_out || !open) begin
        since_sent <= '0;
        last_flit_time <= '0;
      end else begin
        since_sent <= since_sent + 16'd1;
        if (quiet_time) last_flit_time <= since_sent + 16'd1;
      end
      if (progress || timeout_due) silent <= '0;
      else if (open && (out_flits != 0 || payload_ends) &&
          (chunk_out || quiet_time) && silent != '1) silent <= silent + 1'b1;
    end
  end

  assert_retry_tx_timeout_matches_reference: assert property (
    events_timedOut == timeout_due);

  //////////////////
  // Replay limit //
  //////////////////
  // Three replays without an Ack for a new flit, followed by a Retrain
  logic [1:0] tries;
  logic gave_up;
  assign gives_up = events_outOfTries;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      tries <= '0;
      gave_up <= 1'b0;
    end else begin
      if (progress || gives_up) tries <= '0;
      else if (starts && is_replay && !replaying) tries <= tries + 1'b1;
      gave_up <= open && (gave_up || gives_up || events_handshakeFailed);
    end
  end

  assert_retry_tx_at_most_three_replays: assert property (
      starts && is_replay && !replaying |-> tries < 3
  );

  assert_retry_tx_out_of_tries_after_three_replays: assert property (
      events_outOfTries |-> tries == 3 && scheduled
  );

  // No flit is sent until the Retrain
  assert_retry_tx_no_new_flit_before_retrain: assert property (
    gave_up |-> !starts);

  ///////////////////
  // Repeated Naks //
  ///////////////////
  // Longest Ack latency of the Link so far
  logic [11:0] latency, travel;
  logic measures;
  number_t measured_n;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {latency, travel, measured_n} <= '0;
      measures <= 1'b0;
    end else begin
      if (measures && valid_ack &&
          ahead(measured_n, record_bits_number) < MAX_UNACKNOWLEDGED) begin
        if (travel > latency) latency <= travel;
        measures <= 1'b0;
      end else if (scheduled || !open) measures <= 1'b0;
      else if (payload_ends && !measures) begin
        measures <= 1'b1;
        measured_n <= next_n;
        travel <= '0;
      end else if (measures && travel != '1) travel <= travel + 1'b1;
    end
  end

  number_t ignored;
  logic ignore_runs, explicit_payload;
  logic [11:0] ignore_age;
  int ignore_limit;
  number_t sent_n;
  always_comb begin
    ignore_limit = int'(latency) + 2 * int'(settings_flitTime);
    if (latency == 0 || ignore_limit > int'(settings_ignoreTime)) begin
      ignore_limit = int'(settings_ignoreTime);
    end
  end
  assign ignores = ignore_runs && ignored == record_bits_number &&
    int'(ignore_age) < ignore_limit;
  assign sent_n = beat_kind[1] ? replay_now : next_n;
  logic explicit_now;
  assign explicit_now = starts ? is_explicit && !is_nop : explicit_payload;
  number_t ignored_next;
  always_comb begin
    ignored_next = ignored;
    if (got_ack) ignored_next = '0;
    else if (got_nak) begin
      if (record_bits_number == last_sent || starts_nak_replay) begin
        ignored_next = record_bits_number;
      end else if (record_bits_number != ignored) ignored_next = '0;
    end
  end
  logic ignore_begins;
  assign ignore_begins = ends && !beat_kind[2] && ignored != 0 &&
    explicit_now && sent_n == plus(ignored, 1);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {ignored, ignore_age} <= '0;
      {ignore_runs, explicit_payload} <= '0;
    end else begin
      if (starts) explicit_payload <= is_explicit && !is_nop;
      ignored <= ignored_next;
      if (ignored_next != ignored || starts_nak_replay) ignore_runs <= 1'b0;
      else if (ignore_begins) ignore_runs <= 1'b1;
      if (ignore_begins) ignore_age <= '0;
      else if (ignore_runs && ignore_age != '1) begin
        ignore_age <= ignore_age + 1'b1;
      end
    end
  end

  ///////////////////////////
  // Order of flit headers //
  ///////////////////////////
  number_t good;
  logic nak_wanted, ack_due, in_handshake;
  logic [1:0] naks;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      good <= 8'd255;
      nak_wanted <= 1'b0;
      ack_due <= 1'b0;
      after_explicit <= 1'b0;
      naks <= '0;
    end else begin
      if (record_valid) begin
        good <= record_bits_good;
        nak_wanted <= record_bits_nak;
      end
      if (record_valid && record_bits_ackDue) ack_due <= 1'b1;
      else if (starts && start_command == ACK) ack_due <= 1'b0;
      if (!open) begin
        after_explicit <= 1'b0;
        naks <= '0;
      end else begin
        if (starts) begin
          after_explicit <= is_explicit;
          naks <= start_command != NAK ? '0 : naks == 3 ? naks : naks + 1'b1;
        end
        if (timeout_due) begin
          after_explicit <= 1'b0;
          naks <= '0;
        end
      end
    end
  end

  assert_retry_tx_ack_number: assert property (
      starts && !is_explicit |-> start_number == good
  );

  assert_retry_tx_nak_replaces_ack: assert property (
      starts && !is_explicit |-> (start_command == NAK) == nak_wanted
  );

  // Explicit numbers alternate with Acks and Naks as long as one of those is
  // due
  assert_retry_tx_no_second_explicit_number_with_ack_due: assert property (
      starts && is_explicit && after_explicit |->
      !nak_wanted && !ack_due && !in_handshake
  );

  assert_retry_tx_acks_alternate: assert property (
      starts && start_command == ACK |->
      after_explicit || naks inside {1, 2}
  );

  // Single Nak could be lost
  assert_retry_tx_nak_sent_three_times: assert property (
      starts && !in_handshake && naks inside {1, 2} |-> !is_explicit
  );

  assert_retry_tx_naks_stop_after_good_flit: assert property (
      starts && naks == 3 && !in_handshake |-> is_explicit
  );

  assert_retry_tx_handshake_acks_only_after_explicit: assert property (
      starts && in_handshake && !is_explicit |-> after_explicit
  );

  ///////////////////////////////
  // Sequence Number Handshake //
  ///////////////////////////////
  logic heard, heard_number, may_send;
  int explicit_sent, acks_sent, flits_sent;
  logic complete;
  assign complete = explicit_sent == HANDSHAKE_EXPLICIT &&
    acks_sent == HANDSHAKE_ACKS;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {heard, heard_number} <= '0;
      in_handshake <= 1'b1;
      explicit_sent <= 0;
      acks_sent <= 0;
      flits_sent <= 0;
    end else if (!open) begin
      {heard, heard_number} <= '0;
      in_handshake <= 1'b1;
      explicit_sent <= 0;
      acks_sent <= 0;
      flits_sent <= 0;
    end else begin
      if (record_valid && record_bits_epoch == epoch) begin
        heard <= 1'b1;
        if (record_bits_inStep) heard_number <= 1'b1;
      end
      if (in_handshake) begin
        if (starts && is_explicit && explicit_sent < HANDSHAKE_EXPLICIT) begin
          explicit_sent <= explicit_sent + 1;
        end
        if (starts && start_command == ACK && heard_number &&
            acks_sent < HANDSHAKE_ACKS) acks_sent <= acks_sent + 1;
        if (ends) flits_sent <= flits_sent + 1;
      end
      if (complete) in_handshake <= 1'b0;
    end
  end

  assign may_send = open && (may_start || heard) && !gave_up;

  assert_retry_tx_starts_only_when_allowed: assert property (
    starts |-> may_send);

  assert_retry_tx_handshake_starts_with_explicit_number: assert property (
      starts && explicit_sent == 0 && in_handshake |-> is_explicit
  );

  // Beat that RDI has sampled stays, also one that ends the 68B stream. The
  // rest of a cut flit can still be in progress into the sink.
  logic on_offer;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) on_offer <= 1'b0;
    else on_offer <= rdi_irdy && rdi_valid && !rdi_trdy;
  end
  wire free = may_send && !under_way && !on_offer && !sink && !no_place;

  assert_retry_tx_handshake_has_no_idle_cycle: assert property (
      in_handshake && free |-> starts
  );

  assert_retry_tx_handshake_fails: assert property (
      events_handshakeFailed == (open && in_handshake && !complete &&
        !gave_up && flits_sent >= HANDSHAKE_FLITS)
  );

  //////////////
  // Progress //
  //////////////
  // A flit starts at once if an Ack or a Nak is due
  assert_retry_tx_ack_sent_without_wait: assert property (
      free && (ack_due || nak_wanted) |-> starts
  );

  // Acks of this side don't delay payload
  assert_retry_tx_payload_sent_without_wait: assert property (
      free && payload_open && fdi_irdy && fdi_valid && !scheduled &&
      !replaying && out_flits < MAX_OUT |-> starts && is_payload
  );

  assert_retry_tx_ack_sent_within_two_flits: assert property (
      starts && (ack_due || nak_wanted) && after_explicit |->
      !is_explicit
  );

  // Ack that arrives can move the oldest flit, and the row and number follow
  // a cycle later
  assert_retry_tx_replay_starts_within_three_free_cycles: assert property (
      free && scheduled ##1 free && scheduled && !valid_ack ##1
      free && scheduled |->
      starts || gives_up
  );

  // Two Acks follow a Nak that was served, as the last one can be lost
  logic nak_open;
  logic [1:0] acks_after;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      nak_open <= 1'b0;
      acks_after <= 2'd2;
    end else begin
      if (!open) nak_open <= 1'b0;
      else if (got_nak && record_bits_number == last_sent) nak_open <= 1'b1;
      else if (starts && is_explicit) nak_open <= 1'b0;
      if (starts && is_explicit && nak_open ||
          replay_ends && replay_now == last_sent && for_nak) begin
        acks_after <= '0;
      end else if (starts && start_command == ACK && acks_after != 2) begin
        acks_after <= acks_after + 1'b1;
      end
    end
  end

  assert_retry_tx_explicit_number_sent_after_nak: assert property (
      free && nak_open |-> starts
  );

  assert_retry_tx_two_acks_before_quiet: assert property (
      free && acks_after != 2 |-> starts
  );

  assert_retry_tx_quiet_only_with_nothing_pending: assert property (
      ##1 quiet |-> $past(out_flits == 0 && !payload_open && !ack_due &&
        !nak_wanted && !nak_open && acks_after == 2 && !under_way)
  );

  // Without such a reason the Link stays idle
  assert_retry_tx_nop_only_with_a_reason: assert property (
      starts && is_nop |-> in_handshake || ack_due || nak_wanted || nak_open ||
      acks_after != 2 || scheduled || IS_68B && in_stream
  );

  ////////////
  // Covers //
  ////////////
  cover_retry_tx_nak_replay: cover property (
      starts && is_replay && !replaying && for_nak
  );

  cover_retry_tx_second_flit_replayed: cover property (
      starts && is_replay && replaying && !is_explicit
  );

  cover_retry_tx_replay_ends: cover property (
      replay_ends && replay_now == last_sent && out_flits > 1
  );

  cover_retry_tx_replay_canceled_by_ack: cover property (
    $fell(scheduled) && !replaying);

  cover_retry_tx_handshake_done: cover property ($fell(in_handshake) && open);

  cover_retry_tx_full: cover property (out_flits == MAX_OUT);

  cover_retry_tx_nak_ignored: cover property (got_nak && ignores);

  cover_retry_tx_invalid_ack_reported: cover property (events_badAck);

  cover_retry_tx_nak_sent_three_times: cover property (
    naks == 3 && !in_handshake);

  cover_retry_tx_quiet_only_with_nothing_pending: cover property (
    quiet && next_n != 1);

endmodule

bind RetryTxView retry_tx_fv u_fv (.*);
