// Checks how many packets the link may start before a word of the training
// logic, whatever the Adapter sends. It accompanies the channel's own checker,
// which proves that these words leave in the order they came.

module phy_word_turns_fv
  import verif_cfg_pkg::*, sideband_packet_pkg::*;
#(
  // Maximum number of words inside that haven't started
  parameter int MAX_WORDS_HELD = 2,

  // Adapter has at most one turn between two of these words
  parameter int MAX_ADAPTER_GRANTS = 1,
  localparam int COUNT_WIDTH = 4
) (
  input logic clk,
  input logic rst,
  input logic linkReset,
  input logic layer_in_valid,
  input logic layer_in_ready,
  input logic serializer_mode,
  input logic serializer_valid,
  input logic serializer_ready,
  input packet_t serializer_bits,
  input logic serializer_sending,
  input logic ltsm_word_starts,
  input logic no_pl_cfg_credit,
  input logic no_lp_cfg_credit,
  input logic start_tracking,
  input logic ltsm_tx_buffer_full,
  input logic skid_buffer_full,
  input logic skid_buffer_has_ltsm_word,
  input logic ltsm_granted_last,
  output logic [COUNT_WIDTH-1:0] ltsm_words_pending,
  output logic [7:0] wait_ui
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  typedef logic [COUNT_WIDTH-1:0] word_count_t;

  // Serializer has one packet at a time, and the line is low for a while
  // after each. It may take the next one in that time, so the start counted
  // here is up to 32 UI before the first bit.
  wire packet_start = serializer_valid && serializer_ready;
  wire ltsm_word_accepted = layer_in_valid && layer_in_ready;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      ltsm_words_pending <= '0;
    end else begin
      ltsm_words_pending <=
        ltsm_words_pending + word_count_t'(ltsm_word_accepted) - word_count_t'(ltsm_word_starts);
    end
  end

  // ==========================================================================
  typedef enum logic [1:0] {WORD_NONE, WORD_OFFERED, WORD_ACCEPTED} word_state_e;
  word_state_e word_state;

  // Words ahead that haven't started, now and at the start of the count,
  // and the packets started since the word was offered and since it was
  // accepted. A start in the first cycle is counted too.
  word_count_t words_ahead_q, words_ahead_at_offer, words_ahead_at_acceptance, starts_since_offer,
    starts_since_acceptance;
  wire tracking_starts = word_state == WORD_NONE && layer_in_valid && start_tracking;
  wire tracked_word_offered = tracking_starts || word_state == WORD_OFFERED && layer_in_valid;
  wire word_count_t words_ahead = tracking_starts ? ltsm_words_pending : words_ahead_q;
  wire tracked_word_inside = word_state == WORD_ACCEPTED || tracked_word_offered && layer_in_ready;
  wire tracked_word_starts = tracked_word_inside && ltsm_word_starts && words_ahead == '0;
  wire other_packet_starts = packet_start && !tracked_word_starts;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      word_state <= WORD_NONE;
      {words_ahead_q, words_ahead_at_offer, words_ahead_at_acceptance} <= '0;
      {starts_since_offer, starts_since_acceptance} <= '0;
    end else begin
      if (tracked_word_starts) word_state <= WORD_NONE;
      else if (tracked_word_inside) word_state <= WORD_ACCEPTED;
      else word_state <= tracked_word_offered ? WORD_OFFERED : WORD_NONE;
      words_ahead_q <= words_ahead - word_count_t'(ltsm_word_starts && words_ahead != '0);
      if (tracking_starts) begin
        words_ahead_at_offer <= ltsm_words_pending;
        starts_since_offer <= word_count_t'(other_packet_starts);
      end else if (other_packet_starts && starts_since_offer != '1) begin
        starts_since_offer <= starts_since_offer + 1'b1;
      end
      if (tracked_word_offered) begin
        words_ahead_at_acceptance <= words_ahead;
        starts_since_acceptance <= word_count_t'(other_packet_starts);
      end else if (other_packet_starts && starts_since_acceptance != '1) begin
        starts_since_acceptance <= starts_since_acceptance + 1'b1;
      end
    end
  end

  // Once it is accepted, only the words ahead of it and one packet of the
  // Adapter start before it
  assert_ltsm_word_turns_starts_after_acceptance_bounded: assert property (
      word_state == WORD_ACCEPTED && other_packet_starts |->
        starts_since_acceptance < words_ahead_at_acceptance + word_count_t'(MAX_ADAPTER_GRANTS)
  );

  assert_ltsm_word_turns_accepted_words_bounded: assert property (
      ltsm_word_accepted |-> ltsm_words_pending < word_count_t'(MAX_WORDS_HELD)
  );

  // Word without a free place may have one turn of the Adapter before each
  // word ahead of it. With both places full the first word is next, which saves
  // one turn.
  function automatic word_count_t max_starts_before_word(word_count_t word_count);
    return word_count + word_count +
      (word_count == word_count_t'(MAX_WORDS_HELD) ? '0 : word_count_t'(MAX_ADAPTER_GRANTS));
  endfunction

  assert_ltsm_word_turns_starts_after_offer_bounded: assert property (
      word_state != WORD_NONE && other_packet_starts |->
        starts_since_offer < max_starts_before_word(words_ahead_at_offer)
  );

  // Counts the starts in all the time without a free place, whether or not a
  // word is on offer
  localparam int MAX_STARTS_WHILE_BLOCKED = 2;
  word_count_t starts_while_blocked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) starts_while_blocked <= '0;
    else if (layer_in_ready) starts_while_blocked <= '0;
    else if (packet_start && starts_while_blocked != '1) begin
      starts_while_blocked <= starts_while_blocked + 1'b1;
    end
  end

  assert_ltsm_word_turns_starts_while_blocked_bounded: assert property (
      !layer_in_ready && packet_start |->
        starts_while_blocked < word_count_t'(MAX_STARTS_WHILE_BLOCKED)
  );

  assert_ltsm_word_turns_place_free_after_max_starts: assert property (
      !layer_in_ready && starts_while_blocked == word_count_t'(MAX_STARTS_WHILE_BLOCKED) |=>
        layer_in_ready
  );

  // Link is never idle during that time
  assert_ltsm_word_turns_link_busy_while_blocked: assert property (
      !layer_in_ready |-> serializer_valid
  );

  // Serializer treats a reset of the link side as its own reset. In that
  // cycle nothing is assumed of it, and it is offered nothing that it could
  // lose.
  localparam int LOW_UI = 32;
  localparam int PACKET_UI = 2 * (SERIAL_BITS + LOW_UI);
  sideband_serializer_time_props #(.SERIALIZER_IS_DUT(1'b0)) u_time (
    .clk, .rst(rst || linkReset), .packet_mode(serializer_mode),
    .valid(serializer_valid), .ready(serializer_ready),
    .bits(serializer_bits), .sending(serializer_sending), .wait_ui);

  assert_ltsm_word_turns_no_packet_in_link_reset: assert property (
      linkReset |-> !serializer_valid
  );

  //////////////////////////
  // Maximum count covers //
  //////////////////////////
  wire max_wait_reached =
    tracked_word_starts && word_state == WORD_ACCEPTED && words_ahead_at_acceptance == '0 &&
      starts_since_acceptance == word_count_t'(MAX_ADAPTER_GRANTS);
  logic data_packet_passed, short_packet_passed;
  wire adapter_packet_starts = packet_start && !ltsm_word_starts;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {data_packet_passed, short_packet_passed} <= '0;
    end else begin
      data_packet_passed <= data_packet_passed && !tracked_word_offered ||
        adapter_packet_starts && has_data(opcode(serializer_bits));
      short_packet_passed <= short_packet_passed && !tracked_word_offered ||
        adapter_packet_starts && !has_data(opcode(serializer_bits));
    end
  end

  cover_ltsm_word_turns_max_wait_after_data_packet: cover property (
      max_wait_reached && data_packet_passed
  );

  cover_ltsm_word_turns_max_wait_after_short_packet: cover property (
      max_wait_reached && short_packet_passed
  );

  cover_ltsm_word_turns_max_wait_without_pl_cfg_credit: cover property (
      max_wait_reached && no_pl_cfg_credit
  );

  cover_ltsm_word_turns_max_wait_without_lp_cfg_credit: cover property (
      max_wait_reached && no_lp_cfg_credit
  );

  cover_ltsm_word_turns_max_wait_behind_one_word: cover property (
      tracked_word_starts && word_state == WORD_ACCEPTED && words_ahead_at_acceptance == 1 &&
        starts_since_acceptance == word_count_t'(MAX_ADAPTER_GRANTS + 1)
  );
  for (genvar word_count = 0; word_count <= MAX_WORDS_HELD; word_count++) begin : g_first
    cover_ltsm_word_turns_max_wait_from_offer: cover property (
        tracked_word_starts && words_ahead_at_offer == word_count_t'(word_count) &&
          starts_since_offer == max_starts_before_word(word_count_t'(word_count))
    );
  end
  wire max_block_reached =
    !layer_in_ready && starts_while_blocked == word_count_t'(MAX_STARTS_WHILE_BLOCKED);

  cover_ltsm_word_turns_max_block_with_word_offered: cover property (
      max_block_reached && layer_in_valid
  );

  cover_ltsm_word_turns_max_block_without_pl_cfg_credit: cover property (
      max_block_reached && no_pl_cfg_credit
  );

  cover_ltsm_word_turns_max_block_without_lp_cfg_credit: cover property (
      max_block_reached && no_lp_cfg_credit
  );

  // Maximum again after a reset of the link side. The flops record what
  // happened before, so that a search in steps can continue from there.
  logic max_wait_before, max_wait_reset, max_block_before, max_block_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {max_wait_before, max_wait_reset, max_block_before, max_block_reset} <= '0;
    end else begin
      max_wait_before <= max_wait_before || max_wait_reached;
      max_wait_reset <= max_wait_reset || max_wait_before && linkReset;
      max_block_before <= max_block_before || max_block_reached;
      max_block_reset <= max_block_reset || max_block_before && linkReset;
    end
  end

  cover_ltsm_word_turns_max_wait_after_link_reset: cover property (
      max_wait_reached && max_wait_reset
  );

  cover_ltsm_word_turns_max_block_after_link_reset: cover property (
      max_block_reached && max_block_reset
  );

  // ==========================================================================
  assert_ltsm_word_turns_inv_pending_matches_buffers: assert property (
      ltsm_words_pending == word_count_t'(skid_buffer_has_ltsm_word) +
        word_count_t'(ltsm_tx_buffer_full)
  );

  assert_ltsm_word_turns_inv_ready_means_buffer_empty: assert property (
      layer_in_ready == !ltsm_tx_buffer_full
  );

  assert_ltsm_word_turns_inv_last_grant_known: assert property (
      skid_buffer_full ? ltsm_granted_last == skid_buffer_has_ltsm_word : !skid_buffer_has_ltsm_word
  );

  // Starts until that of the first word inside, and two more for each further
  // word
  wire word_count_t starts_until_first_word = skid_buffer_has_ltsm_word ? 1 :
    1 + word_count_t'(skid_buffer_full) + word_count_t'(!skid_buffer_full && ltsm_granted_last);
  wire word_count_t starts_until_tracked_word =
    starts_until_first_word + words_ahead_q + words_ahead_q;

  assert_ltsm_word_turns_inv_all_ahead_when_offered: assert property (
      word_state == WORD_OFFERED |-> words_ahead_q == ltsm_words_pending
  );

  assert_ltsm_word_turns_inv_accepted_word_pending: assert property (
      word_state == WORD_ACCEPTED |-> words_ahead_q < ltsm_words_pending
  );

  // Keeps the sums below within their bit widths
  localparam word_count_t MAX_STARTS_COUNTED = word_count_t'(2 * MAX_WORDS_HELD + 1);

  assert_ltsm_word_turns_inv_counts_bounded: assert property (
      (word_state == WORD_NONE || starts_since_offer <= MAX_STARTS_COUNTED) &&
        (word_state != WORD_ACCEPTED || starts_since_acceptance <= MAX_STARTS_COUNTED) &&
        starts_while_blocked <= MAX_STARTS_COUNTED
  );

  assert_ltsm_word_turns_inv_starts_left_after_acceptance: assert property (
      word_state == WORD_ACCEPTED |-> starts_since_acceptance + starts_until_tracked_word <=
        words_ahead_at_acceptance + word_count_t'(MAX_ADAPTER_GRANTS + 1)
  );

  assert_ltsm_word_turns_inv_starts_left_after_offer: assert property (word_state != WORD_NONE |->
    starts_since_offer + starts_until_tracked_word <=
      max_starts_before_word(words_ahead_at_offer) + 1'b1);

  assert_ltsm_word_turns_inv_words_ahead_decrease: assert property (word_state != WORD_NONE |->
    words_ahead_q <= words_ahead_at_offer && words_ahead_at_offer <=
      word_count_t'(MAX_WORDS_HELD) &&
        (word_state == WORD_OFFERED || words_ahead_at_acceptance < word_count_t'(MAX_WORDS_HELD)));
  wire word_count_t starts_until_place_free =
    skid_buffer_has_ltsm_word ? 2 : word_count_t'(skid_buffer_full || ltsm_granted_last);

  assert_ltsm_word_turns_inv_starts_left_while_blocked: assert property (!layer_in_ready |->
    starts_while_blocked + starts_until_place_free <= word_count_t'(MAX_STARTS_WHILE_BLOCKED));

  assert_ltsm_word_turns_inv_link_busy_with_word_pending: assert property (
      ltsm_words_pending != '0 |-> serializer_valid
  );
  localparam int MAX_BUSY_UI = PACKET_UI + LOW_UI - 1;

  // When the serializer takes a packet the skid buffer is free, and our words
  // behind it move up one place in one cycle
  assert_ltsm_word_turns_inv_busy_time_bounded: assert property (
      wait_ui <= 8'(MAX_BUSY_UI) - 8'(skid_buffer_full) -
        8'(skid_buffer_has_ltsm_word && ltsm_tx_buffer_full)
  );

  // Word moves from the buffer to the skid buffer in the cycle after the skid
  // buffer is free, and it is free when the serializer takes a packet
  assert_ltsm_word_turns_inv_word_moves_to_skid_buffer: assert property (
      ltsm_tx_buffer_full && !skid_buffer_full |-> wait_ui >= 8'(PACKET_UI / 2)
  );

endmodule

bind LogPhySidebandChannelView phy_word_turns_fv u_turns (
  .serializer_mode(dut.linkNode.serializer.io_ctrl_txMode),
  .serializer_valid(dut.linkNode.serializer.io_in_valid),
  .serializer_ready(dut.linkNode.serializer.io_in_ready),
  .serializer_bits(dut.linkNode.serializer.io_in_bits),
  .serializer_sending(dut.linkNode.serializer.io_ctrl_sending),
  .ltsm_word_starts(u_fv.serializer_accepted_ltsm_word),
  .no_pl_cfg_credit(u_fv.pl_cfg_credits_available == '0),
  .no_lp_cfg_credit(u_fv.lp_cfg_credits_available == '0),
  .start_tracking(),
  .ltsm_tx_buffer_full(u_fv.inv_ltsm_tx_buffer_full),
  .skid_buffer_full(u_fv.inv_skid_buffer_full),
  .skid_buffer_has_ltsm_word(u_fv.inv_skid_buffer_has_ltsm_word),
  .ltsm_granted_last(u_fv.inv_arbiter_last_granted),
  .ltsm_words_pending(),
  .wait_ui(),
  .*);
