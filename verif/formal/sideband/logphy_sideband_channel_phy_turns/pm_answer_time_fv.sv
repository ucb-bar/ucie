// Checks that the answer to a PM request of the remote is sent in time,
// measured from the cycle in which RDI takes the request to the last data bit
// of PMNAK. The queue in front of the channel is a model here, and so is what
// RDI offers to it.

module pm_answer_time_fv
  import sideband_packet_pkg::*;
#(
  // RDI offers PMNAK this many cycles after it took the request
  parameter int MIN_RESPONSE_CYCLES = 800,

  // Last data bit is sent at most this many cycles after that. The low time
  // of the line after that bit isn't counted.
  parameter int MAX_RESPONSE_CYCLES = 1437,
  localparam int TIME_WIDTH = 12,
  localparam int COUNT_WIDTH = 4
) (
  input logic clk,
  input logic rst,
  input logic linkReset,
  input logic link_ctrl_txMode,
  input logic link_ctrl_freezeAcceptingPackets,
  input logic layer_in_valid,
  input logic layer_in_ready,
  input packet_t layer_in_bits,
  input packet_t serializer_bits,
  input logic serializer_sending,
  input logic ltsm_word_starts,
  input logic [COUNT_WIDTH-1:0] ltsm_words_pending,

  // Free, for any request, with or without a word of RDI on offer, and for the
  // cycle in which the queue takes one
  input logic start_tracking,
  input logic rdi_word_offered,
  input logic queue_accepts_word,
  input logic [7:0] wait_ui,
  input logic ltsm_tx_buffer_full,
  input logic skid_buffer_full,
  input logic skid_buffer_has_ltsm_word,
  input logic ltsm_granted_last,
  input packet_t ltsm_tx_buffer_word,
  input packet_t skid_buffer_packet
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  typedef logic [COUNT_WIDTH-1:0] word_count_t;
  typedef logic [TIME_WIDTH-1:0] ui_t;
  localparam int LOW_UI = 32;
  localparam int SERIAL_UI = SERIAL_BITS + LOW_UI;
  localparam int PACKET_UI = 2 * SERIAL_UI;

  // Answer is due from the cycle after RDI took the request, which is cycle
  // 1. By then the queue may have a word, and RDI may have one on offer. After
  // that the only further word is PMNAK. A freeze ends the obligation, as the
  // link then goes to RESET and nothing is owed any more.
  wire frozen = linkReset || !link_ctrl_txMode ||
    link_ctrl_freezeAcceptingPackets;
  typedef enum logic [1:0] {RESPONSE_IDLE, RESPONSE_PENDING, RESPONSE_LEAVING} response_state_e;
  response_state_e response_state;
  wire request_accepted = response_state == RESPONSE_IDLE && start_tracking && !frozen;
  wire response_pending = request_accepted || response_state == RESPONSE_PENDING;
  ui_t cycles_since_request_q;
  wire ui_t cycles_since_request = request_accepted ? ui_t'(1) : cycles_since_request_q;

  // Word in the queue, and the one RDI had on offer from before
  logic queue_full_q, older_word_offered_q, response_queued_q;
  wire queue_full = request_accepted ? layer_in_valid : queue_full_q;
  wire older_word_offered = request_accepted ? rdi_word_offered : older_word_offered_q;
  wire response_queued = !request_accepted && response_queued_q;
  wire response_offered = response_pending && !older_word_offered && !response_queued &&
    cycles_since_request >= ui_t'(MIN_RESPONSE_CYCLES);

  // Words from before that haven't started. They go first.
  word_count_t older_words_pending_q;
  wire word_count_t older_words_pending = request_accepted ?
    ltsm_words_pending + word_count_t'(layer_in_valid) + word_count_t'(rdi_word_offered) :
      older_words_pending_q;
  wire completion_starts = response_pending && ltsm_word_starts && older_words_pending == '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      response_state <= RESPONSE_IDLE;
      cycles_since_request_q <= '0;
      {queue_full_q, older_word_offered_q, response_queued_q} <= '0;
      older_words_pending_q <= '0;
    end else begin
      if (response_pending) begin
        response_state <=
          completion_starts ? RESPONSE_LEAVING : frozen ? RESPONSE_IDLE : RESPONSE_PENDING;
      end else if (response_state == RESPONSE_LEAVING && !serializer_sending) begin
        response_state <= RESPONSE_IDLE;
      end
      cycles_since_request_q <= cycles_since_request + ui_t'(cycles_since_request != '1);
      queue_full_q <= queue_accepts_word || queue_full && !layer_in_ready;
      older_word_offered_q <= older_word_offered && !queue_accepts_word;
      response_queued_q <= response_queued || queue_accepts_word && response_offered;
      older_words_pending_q <=
        older_words_pending - word_count_t'(ltsm_word_starts && older_words_pending != '0);
    end
  end

  assume_pmnak_time_queue_drives_channel: assume property (
      response_state == RESPONSE_PENDING |-> layer_in_valid == queue_full_q
  );

  // Word enters when there is a place, which includes one that becomes free
  // in the same cycle, and at the latest when the queue is empty. For PMNAK
  // logical_phy proves that with assert_logical_phy_pmnak_accepted_at_once, and
  // for the word that was on offer before with
  // assert_logical_phy_earlier_offer_accepted.
  assume_pmnak_time_queue_accepts_only_with_room: assume property (
      queue_accepts_word |-> response_pending && (older_word_offered || response_offered) &&
        (!queue_full || layer_in_ready)
  );

  assume_pmnak_time_empty_queue_accepts_word: assume property (
      response_pending && !frozen && (older_word_offered || response_offered) && !queue_full |->
        queue_accepts_word
  );

  // None of our words has data, including those inside when the request
  // arrives. For RDI's words that always holds. The LTSM sends none with data
  // in ACTIVE and in PHYRETRAIN, as
  // assert_link_training_no_data_packet_on_up_link shows, and the request can't
  // arrive outside of those states. What left before ACTIVE has been sent, as
  // the remote has seen our answer for Active, which followed it. The request
  // also leaves the remote ahead of its messages for the Retrain. RDI takes it
  // immediately, as the remote has no other request open then
  // (assert_rdi_ctrl_remote_req_taken). One word with data would add 96 cycles,
  // which still fits in the 2 us.
  word_count_t data_words_pending;
  wire ltsm_word_accepted = layer_in_valid && layer_in_ready;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      data_words_pending <= '0;
    end else begin
      data_words_pending <= data_words_pending +
        word_count_t'(ltsm_word_accepted && has_data(opcode(layer_in_bits))) -
        word_count_t'(ltsm_word_starts && has_data(opcode(serializer_bits)));
    end
  end

  assume_pmnak_time_no_data_word_at_request: assume property (
      request_accepted |-> data_words_pending == '0
  );

  assume_pmnak_time_no_data_word_after_request: assume property (
      response_pending && layer_in_valid |-> !has_data(opcode(layer_in_bits))
  );

  // Last cycle with serializer_sending is that of the last data bit
  assert_pmnak_time_max_response_time: assert property (
      response_pending && !frozen || response_state == RESPONSE_LEAVING && serializer_sending |->
        cycles_since_request <= ui_t'(MAX_RESPONSE_CYCLES)
  );

  // PMNAK finds the queue empty and enters immediately, so only the packets in
  // the channel are ahead of it
  assert_pmnak_time_queue_free_for_response: assert property (
      response_offered && cycles_since_request == ui_t'(MIN_RESPONSE_CYCLES) |-> !queue_full
  );

  assert_pmnak_time_older_word_gone: assert property (
      response_pending && cycles_since_request == ui_t'(MIN_RESPONSE_CYCLES) |-> !older_word_offered
  );

  logic four_words_were_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) four_words_were_pending <= 1'b0;
    else if (request_accepted) four_words_were_pending <= older_words_pending == word_count_t'(4);
  end

  cover_pmnak_time_four_words_before_response: cover property (
      response_state == RESPONSE_LEAVING && !serializer_sending && four_words_were_pending
  );

  cover_pmnak_time_no_word_before_response: cover property (
      request_accepted && older_words_pending == '0
  );

  // No earlier bound holds
  cover_pmnak_time_max_response_time: cover property (
      response_state == RESPONSE_LEAVING && serializer_sending &&
        cycles_since_request == ui_t'(MAX_RESPONSE_CYCLES)
  );

  ///////////////////
  // Proof helpers //
  ///////////////////
  // Upper bound on the remaining time, which never grows as time passes. The
  // first word takes some cycles to reach the arbiter, and in that time the
  // Adapter may get one more turn.
  wire channel_empty = response_state == RESPONSE_PENDING && ltsm_words_pending == '0;
  wire ui_t cycles_to_enter = !channel_empty ? ui_t'(1) : queue_full_q ? ui_t'(2) : ui_t'(3);
  wire ui_t cycles_until_line_free =
    ui_t'(wait_ui) > cycles_to_enter ? ui_t'(wait_ui) : cycles_to_enter;
  wire word_count_t adapter_packets_first = !channel_empty ?
    (skid_buffer_has_ltsm_word ? '0 :
      word_count_t'(skid_buffer_full) + word_count_t'(!skid_buffer_full && ltsm_granted_last)) :
    ui_t'(wait_ui) > ui_t'(LOW_UI) + cycles_to_enter ? word_count_t'(1) : word_count_t'(2);
  function automatic ui_t count_times_cycles(word_count_t word_count, int cycles);
    count_times_cycles = '0;
    for (int i = 0; i < 6; i++) begin
      if (word_count_t'(i) < word_count) count_times_cycles += ui_t'(cycles);
    end
  endfunction

  // Time until the first bit of PMNAK, with a turn of the Adapter after each
  // word
  wire ui_t cycles_until_response =
    cycles_until_line_free + count_times_cycles(adapter_packets_first, PACKET_UI) +
      count_times_cycles(older_words_pending_q, SERIAL_UI + PACKET_UI);

  assert_pmnak_time_inv_state_and_time_consistent: assert property (
      response_state inside {RESPONSE_IDLE, RESPONSE_PENDING, RESPONSE_LEAVING} &&
        (response_state == RESPONSE_IDLE ||
          cycles_since_request_q >= ui_t'(2) && cycles_since_request_q <=
            ui_t'(MAX_RESPONSE_CYCLES + 1))
  );

  assert_pmnak_time_inv_word_count_consistent: assert property (
      response_state == RESPONSE_PENDING |->
        older_words_pending_q + word_count_t'(response_queued_q) == ltsm_words_pending +
          word_count_t'(queue_full_q) + word_count_t'(older_word_offered_q)
  );

  assert_pmnak_time_inv_older_words_bounded: assert property (response_state == RESPONSE_PENDING |->
    older_words_pending_q <= word_count_t'(4) && !(older_word_offered_q && response_queued_q) &&
      (!response_queued_q || cycles_since_request_q > ui_t'(MIN_RESPONSE_CYCLES)));

  assert_pmnak_time_inv_response_queued_after_minimum: assert property (
      response_state == RESPONSE_PENDING && cycles_since_request_q > ui_t'(MIN_RESPONSE_CYCLES) |->
        response_queued_q && !older_word_offered_q
  );

  assert_pmnak_time_inv_data_words_match_buffers: assert property (
      data_words_pending ==
        word_count_t'(skid_buffer_has_ltsm_word && has_data(opcode(skid_buffer_packet))) +
          word_count_t'(ltsm_tx_buffer_full && has_data(opcode(ltsm_tx_buffer_word)))
  );

  assert_pmnak_time_inv_no_data_word_pending: assert property (
      response_state == RESPONSE_PENDING |-> data_words_pending == '0
  );

  // It holds as soon as there is a word, either an earlier one or PMNAK itself,
  // as the minimum response time has passed before the last of the earlier
  // words has been sent
  assert_pmnak_time_inv_time_left_bounded: assert property (
      response_state == RESPONSE_PENDING && (older_words_pending_q != '0 || response_queued_q) |->
        cycles_since_request_q + cycles_until_response + ui_t'(SERIAL_BITS - 1) <=
          ui_t'(MAX_RESPONSE_CYCLES)
  );

  // While places are free the queue empties immediately. That happens in the
  // first cycles, and later only just after a word of ours started, with others
  // inside.
  wire older_word_outside =
    response_state == RESPONSE_PENDING && (queue_full_q || older_word_offered_q) &&
      !response_queued_q;

  // Both are present only if the queued word found no place from the start on
  wire ui_t last_fill_cycle =
    !queue_full_q ? ui_t'(2) : older_word_offered_q ? ui_t'(1) : ui_t'(3);

  assert_pmnak_time_inv_buffer_fills_early: assert property (
      older_word_outside && !ltsm_tx_buffer_full |-> cycles_since_request_q <= last_fill_cycle ||
        queue_full_q && wait_ui >= 8'(SERIAL_UI - 1)
  );

  assert_pmnak_time_inv_outside_word_waits_briefly: assert property (
      older_word_outside && ltsm_words_pending == '0 |-> cycles_since_request_q <= last_fill_cycle
  );

  assert_pmnak_time_inv_leaves_within_maximum: assert property (
      response_state == RESPONSE_LEAVING |-> wait_ui >= 8'(LOW_UI) &&
        cycles_since_request_q + ui_t'(wait_ui) <= ui_t'(MAX_RESPONSE_CYCLES + LOW_UI + 1)
  );

endmodule

bind LogPhySidebandChannelView pm_answer_time_fv u_answer (
  .serializer_bits(dut.linkNode.serializer.io_in_bits),
  .serializer_sending(dut.linkNode.serializer.io_ctrl_sending),
  .ltsm_word_starts(u_fv.serializer_accepted_ltsm_word),
  .ltsm_words_pending(u_turns.ltsm_words_pending),
  .start_tracking(),
  .rdi_word_offered(),
  .queue_accepts_word(),
  .wait_ui(u_turns.wait_ui),
  .ltsm_tx_buffer_full(u_fv.inv_ltsm_tx_buffer_full),
  .skid_buffer_full(u_fv.inv_skid_buffer_full),
  .skid_buffer_has_ltsm_word(u_fv.inv_skid_buffer_has_ltsm_word),
  .ltsm_granted_last(u_fv.inv_arbiter_last_granted),
  .ltsm_tx_buffer_word(u_fv.inv_ltsm_tx_buffer_word),
  .skid_buffer_packet(u_fv.inv_skid_buffer_packet),
  .*);
