// Proof helpers that relate the registers of Retry to the reference model of
// the checker

module retry_tx_inv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
  import spec_retry_pkg::*;
#(
  localparam int ROW_W = $clog2(BUFFER_ROWS),
  localparam int BEATS = IS_68B ? 1 : FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1,
  localparam int MAX_OUT =
    BUFFER_FLITS < MAX_UNACKNOWLEDGED ? BUFFER_FLITS : MAX_UNACKNOWLEDGED
) (
  input logic clk,
  input logic rst,
  input logic open,
  input logic record_valid,
  input number_t next_n,
  input number_t acked,
  input number_t last_sent,
  input int out_flits,
  input logic scheduled,
  input logic replaying,
  input logic for_nak,
  input number_t scheduled_from,
  input number_t replay_n,
  input logic [8:0] silent,
  input logic [15:0] since_sent,
  input logic [15:0] last_flit_time,
  input logic [1:0] tries,
  input logic gave_up,
  input logic [11:0] latency,
  input logic measures,
  input number_t ignored,
  input logic ignore_runs,
  input logic [11:0] ignore_age,
  input number_t good,
  input logic nak_wanted,
  input logic ack_due,
  input logic after_explicit,
  input logic in_handshake,
  input logic [1:0] naks,
  input logic heard,
  input logic heard_number,
  input int explicit_sent,
  input int acks_sent,
  input int flits_sent,
  input logic nak_open,
  input logic [1:0] acks_after,
  input logic explicit_payload,
  input number_t measured_n,
  input logic [11:0] travel,
  input logic busy,
  input logic sink,
  input logic fdi_offer,
  input logic on_offer,
  input number_t any_n,
  input logic [BEAT_W-1:0] any_place,
  input logic [$clog2(8*N_BYTES)-1:0] any_bit,
  input logic any_known,
  input logic any_value,
  input number_t replay_now,
  input logic replay_taken,
  input logic replay_waits
);

  default disable iff (rst);

  wire [2:0] held = {RetryTxView.path.kindHeld_nop,
    RetryTxView.path.kindHeld_replay, RetryTxView.path.kindHeld_payload};

  // Flit in progress. What waits for RDI can also be a pause.
  logic [BEAT_W-1:0] place;
  logic word_pending, i_beat_held;
  if (IS_68B) begin : g_68b
    assign place = '0;

    // Beat that RDI has sampled and not accepted is a flit, a pause or the
    // rest of one
    assign i_beat_held = RetryTxView.path.committed == on_offer &&
      (!on_offer || held != 0 || RetryTxView.path.pauseHeld ||
       RetryTxView.path.beatFull || RetryTxView.path.pausing);
    assign word_pending = RetryTxView.path.committed && held != 0;
  end else begin : g_256b
    assign i_beat_held = 1'b1;
    assign place = RetryTxView.path.io_retry_place;
    assign word_pending = RetryTxView.path.committed;
  end
  wire i_on_way =
    (place == 0 || word_pending) && (!word_pending || busy && $onehot(held));

  // Protocol Layer holds the offer that RDI has sampled, or the Link has
  // ended
  wire i_offer = !(IS_68B && word_pending && held[0]) || fdi_offer || sink;
  wire i_payload_on_way =
    !(word_pending && held[0]) ||
    (!replaying && out_flits < MAX_OUT);
  wire i_replay_on_way =
    !(word_pending) ||
    (held[1] == replaying);

  wire i_numbers =
    RetryTxView.dut.nextNumber == next_n &&
    RetryTxView.dut.lastSent == last_sent &&
    RetryTxView.dut.lastAcked == acked &&
    int'(RetryTxView.dut.unacked) == out_flits;
  wire i_none_is_zero =
    next_n != 0 && acked != 0 && last_sent != 0 && out_flits <= BUFFER_FLITS;

  // Slots advance with the numbers and wrap around
  wire i_slots =
    RetryTxView.dut.newSlot ==
    SLOT_W'(RetryTxView.dut.oldestSlot + out_flits);
  wire i_replay_slot =
    !(replaying) ||
    (RetryTxView.dut.replaySlot ==
    SLOT_W'(RetryTxView.dut.newSlot - 1 - ahead(replay_n, last_sent)));
  wire i_replay_in_buffer =
    !(replaying) ||
    (replay_n != 0 && ahead(replay_n, last_sent) < BUFFER_FLITS);

  wire i_replay =
    RetryTxView.dut.scheduled == scheduled &&
    RetryTxView.dut.replaying == replaying &&
    (!replaying || RetryTxView.dut.replayNumber == replay_n);
  wire i_scheduled =
    !(scheduled) ||
    (!replaying && out_flits != 0 && scheduled_from != 0 &&
    RetryTxView.dut.scheduledFrom == scheduled_from);
  wire i_for_nak =
    !(scheduled || replaying) ||
    (RetryTxView.dut.forNak == for_nak);

  // Once the replay may begin, the row and the number are valid
  wire i_ready =
    !(scheduled && RetryTxView.dut.ready_REG) ||
    (RetryTxView.dut.replayNumber == plus(acked, 1) &&
    RetryTxView.dut.replaySlot == RetryTxView.dut.oldestSlot);

  wire i_time =
    RetryTxView.dut.timeoutCount == silent &&
    16'(RetryTxView.dut.sinceFlit) == 16'(since_sent - last_flit_time) &&
    16'(since_sent - last_flit_time) < 16'(RetryTxView.settings_flitTime);
  wire i_tries =
    RetryTxView.dut.tries == 3'(2 * tries);
  wire i_stuck =
    RetryTxView.dut.stuck == gave_up;

  wire i_latency =
    RetryTxView.dut.latency == latency &&
    RetryTxView.dut.measuring == measures &&
    (!measures || RetryTxView.dut.measuredNumber == measured_n &&
      RetryTxView.dut.measuredTime == travel);
  wire i_explicit =
    RetryTxView.dut.explicitPayload == explicit_payload;
  wire i_ignored =
    RetryTxView.dut.ignored == ignored &&
    RetryTxView.dut.ignoreStarted == ignore_runs &&
    (!ignore_runs || RetryTxView.dut.ignoreCount == ignore_age);

  wire i_told =
    RetryTxView.dut.good == good && RetryTxView.dut.nakWanted == nak_wanted;
  wire i_owed =
    acks_after <= 2 && RetryTxView.dut.acksOwed ==
      (acks_after == 2 ? 2'(ack_due) : 2'd2 - acks_after) &&
    RetryTxView.dut.explicitOwed == nak_open;
  wire i_turns =
    !(open) ||
    (RetryTxView.dut.lastWasExplicit == after_explicit &&
    RetryTxView.dut.naksSent == naks &&
    !(after_explicit && (naks != 0 || in_handshake && explicit_sent == 0)));
  wire i_handshake =
    RetryTxView.dut.handshake == in_handshake &&
    RetryTxView.dut.heard == heard &&
    RetryTxView.dut.heardNumber == heard_number &&
    int'(RetryTxView.dut.explicitSent) == explicit_sent &&
    int'(RetryTxView.dut.acksSent) == acks_sent &&
    int'(RetryTxView.dut.flitsSent) == flits_sent;

  wire i_handshake_ends =
    explicit_sent <= HANDSHAKE_EXPLICIT && acks_sent <= HANDSHAKE_ACKS &&
    flits_sent <= HANDSHAKE_FLITS + 1 && (!in_handshake ||
      flits_sent + int'(word_pending) <= HANDSHAKE_FLITS + 1 &&
      (gave_up || flits_sent <= HANDSHAKE_FLITS));

  // Each flit that may have to be sent again is in the buffer, and so are the
  // accepted beats of the current flit from FDI
  int any_back;
  logic [SLOT_W-1:0] any_slot;
  logic any_needed, any_comes;
  assign any_back = ahead(any_n, last_sent);
  assign any_slot = SLOT_W'(RetryTxView.dut.newSlot - 1 - any_back);
  assign any_needed = any_n != 0 && (any_back < out_flits ||
    replaying && any_back <= ahead(replay_n, last_sent));
  assign any_comes = word_pending && held[0] && any_n == next_n &&
    place > any_place;
  function automatic logic [ROW_W-1:0] row_at(
      logic [SLOT_W-1:0] slot, logic [BEAT_W-1:0] beat);
    return BEATS > 1 ? ROW_W'({slot, beat}) : ROW_W'(slot);
  endfunction
  wire [ROW_W-1:0] any_at =
    row_at(any_comes ? RetryTxView.dut.newSlot : any_slot, any_place);
  wire [8*N_BYTES:0] any_row = RetryTxView.dut.buffer_ext.Memory[any_at];
  wire i_any_known =
    !(any_comes || any_needed) ||
    (any_known);
  wire i_any_row =
    !(any_needed || any_comes) ||
    (any_row[any_bit] == any_value);
  wire i_any_parity =
    !(any_needed || any_comes) ||
    (!(^any_row));

  // Row that is read belongs to the next beat
  wire i_read =
    !((open || word_pending) && (replaying || scheduled &&
      RetryTxView.dut.ready_REG && !word_pending)) ||
    (RetryTxView.dut.buffer_ext._R0_en_d0 &&
    RetryTxView.dut.buffer_ext._R0_addr_d0 ==
      row_at(RetryTxView.dut.replaySlot, place));

  // Helpers depend on each other, so they are one property
  assert_retry_tx_inv_registers_match_reference: assert property (
      i_beat_held && i_on_way && i_offer && i_payload_on_way &&
          i_replay_on_way &&
      i_numbers && i_none_is_zero && i_slots && i_replay_slot &&
      i_replay_in_buffer && i_replay && i_scheduled && i_for_nak && i_ready &&
      i_time && i_tries && i_stuck && i_latency && i_explicit && i_ignored &&
      i_told && i_owed && i_turns && i_handshake && i_handshake_ends &&
      i_any_known && i_read
  );

  // Which row is read, without its data. With this the rules on the data need
  // only one row and not its position.
  assert_retry_tx_inv_tracked_row_is_read: assert property (
      replay_taken && replay_now == any_n && place == any_place |->
      any_needed && RetryTxView.dut.buffer_ext._R0_en_d0 &&
      RetryTxView.dut.buffer_ext._R0_addr_d0 == any_at
  );

  assert_retry_tx_inv_read_row_stable_while_waiting: assert property (
      replay_waits |-> !RetryTxView.dut.buffer_ext.W0_en ##1
      RetryTxView.dut.buffer_ext._R0_en_d0 &&
      $stable(RetryTxView.dut.buffer_ext._R0_addr_d0)
  );

  // In slices, as a whole row is far too wide to compare at once
  for (genvar b = 0; b < 8 * N_BYTES + 1; b += 32) begin : g_slice
    localparam int W = 8 * N_BYTES + 1 - b < 32 ? 8 * N_BYTES + 1 - b : 32;
    wire [W-1:0] slice = RetryTxView.dut.buffer_ext.R0_data[b +: W];

    assert_retry_tx_inv_read_slice_matches_tracked_row: assert property (
        replay_taken && replay_now == any_n && place == any_place |->
        slice == any_row[b +: W]
    );

    assert_retry_tx_inv_read_slice_stable_while_waiting: assert property (
        replay_waits |=> $stable(slice)
    );
  end

  assert_retry_tx_inv_tracked_bit_in_buffer: assert property (i_any_row);

  assert_retry_tx_inv_tracked_row_parity_even: assert property (i_any_parity);

  // A new Link resets all these flops from the control clock, and the reset is
  // released close to an edge of the running transmit clock. The gate is shut
  // then, and every flop has to keep its reset value over that edge.
  wire [154+4*SLOT_W:0] all = {
    RetryTxView.dut.lastSent,
    RetryTxView.dut.lastAcked,
    RetryTxView.dut.nextNumber,
    RetryTxView.dut.unacked,
    RetryTxView.dut.oldestSlot,
    RetryTxView.dut.newSlot,
    RetryTxView.dut.ignored,
    RetryTxView.dut.ignoreStarted,
    RetryTxView.dut.ignoreCount,
    RetryTxView.dut.scheduled,
    RetryTxView.dut.scheduledFrom,
    RetryTxView.dut.replaying,
    RetryTxView.dut.tries,
    RetryTxView.dut.forNak,
    RetryTxView.dut.stuck,
    RetryTxView.dut.timeoutCount,
    RetryTxView.dut.replayNumber,
    RetryTxView.dut.replaySlot,
    RetryTxView.dut.ready_REG,
    RetryTxView.dut.good,
    RetryTxView.dut.nakWanted,
    RetryTxView.dut.acksOwed,
    RetryTxView.dut.explicitOwed,
    RetryTxView.dut.lastWasExplicit,
    RetryTxView.dut.naksSent,
    RetryTxView.dut.handshake,
    RetryTxView.dut.explicitSent,
    RetryTxView.dut.acksSent,
    RetryTxView.dut.flitsSent,
    RetryTxView.dut.heard,
    RetryTxView.dut.heardNumber,
    RetryTxView.dut.sinceFlit,
    RetryTxView.dut.latency,
    RetryTxView.dut.measuring,
    RetryTxView.dut.measuredNumber,
    RetryTxView.dut.measuredTime,
    RetryTxView.dut.explicitPayload,
    RetryTxView.dut.io_control_waitsForAck_REG,
    RetryTxView.dut.io_control_quiet_REG
  };
  logic untouched;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) untouched <= 1'b1;
    else untouched <= untouched && !open && !record_valid;
  end

  assert_retry_tx_state_unchanged_at_reset_release: assert property (
    untouched |-> !word_pending && all == {
    8'hff, 8'hff, 8'h1, (SLOT_W+1)'(0), SLOT_W'(0), SLOT_W'(0), 8'h0, 1'h0,
    12'h0, 1'h0, 8'h0, 1'h0, 3'h0, 1'h0, 1'h0, 9'h0, 8'h1, SLOT_W'(0), 1'h0,
    8'hff, 1'h0, 2'h0, 1'h0, 1'h0, 2'h0, 1'h1, 4'h0, 2'h0, 8'h0, 1'h0, 1'h0,
    8'h0, 12'h0, 1'h0, 8'h0, 12'h0, 1'h0, 1'h0, 1'h0
  });

endmodule

bind RetryTxView retry_tx_inv u_inv (
  .clk, .rst, .open, .record_valid, .next_n(u_fv.next_n), .acked(u_fv.acked),
  .last_sent(u_fv.last_sent), .out_flits(u_fv.out_flits),
  .scheduled(u_fv.scheduled), .replaying(u_fv.replaying),
  .for_nak(u_fv.for_nak), .scheduled_from(u_fv.scheduled_from),
  .replay_n(u_fv.replay_n), .silent(u_fv.silent), .since_sent(u_fv.since_sent),
  .last_flit_time(u_fv.last_flit_time),
  .tries(u_fv.tries), .gave_up(u_fv.gave_up), .latency(u_fv.latency),
  .measures(u_fv.measures), .ignored(u_fv.ignored),
  .ignore_runs(u_fv.ignore_runs), .ignore_age(u_fv.ignore_age),
  .good(u_fv.good), .nak_wanted(u_fv.nak_wanted), .ack_due(u_fv.ack_due),
  .after_explicit(u_fv.after_explicit), .in_handshake(u_fv.in_handshake),
  .naks(u_fv.naks), .heard(u_fv.heard), .heard_number(u_fv.heard_number),
  .explicit_sent(u_fv.explicit_sent), .acks_sent(u_fv.acks_sent),
  .flits_sent(u_fv.flits_sent), .nak_open(u_fv.nak_open),
  .acks_after(u_fv.acks_after), .explicit_payload(u_fv.explicit_payload),
  .measured_n(u_fv.measured_n), .travel(u_fv.travel), .busy,
  .sink, .fdi_offer(fdi_irdy && fdi_valid), .on_offer(u_fv.on_offer),
  .any_n(u_fv.any_n), .any_place(u_fv.any_place), .any_bit(u_fv.any_bit),
  .any_known(u_fv.any_known), .any_value(u_fv.any_value),
  .replay_now(u_fv.replay_now),
  .replay_taken(u_fv.beat_taken && u_fv.beat_kind[1]),
  .replay_waits(u_fv.rdi_irdy && u_fv.rdi_valid && !u_fv.rdi_trdy &&
    u_fv.beat_kind[1]));
