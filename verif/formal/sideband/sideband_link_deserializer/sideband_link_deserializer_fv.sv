// Checks that the sideband deserializer receives every RAW word that the remote
// sends after the local reset, wherever in the remote's bit stream that reset
// ends. The two dies leave reset at different times, and the pattern words of
// SBINIT are only 32 UI apart, so the remote may be inside a word when the
// reset ends. It assumes the remote's word length and gaps, and a consumer that
// accepts each word within a few cycles.

module sideband_link_deserializer_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic rx_en_in,
  input logic rx_data_in,
  input logic rx_en,
  input logic rx_data,
  input logic rx_packet_in,
  input logic flush_in,
  input logic rx_packet,
  input logic flush,
  input logic rx_valid,
  input logic rx_ready,
  input logic [127:0] rx_bits,
  input logic rx_invalid,
  input logic rx_out_packet,
  input logic rx_cp_err,
  input logic rx_packet_lost,
  input logic pick
);

  default disable iff (rst);

  // Clocks are free, so no clock edge is guaranteed during the reset. The
  // registers of this checker reset asynchronously, as those of the
  // deserializer do.

  // RAW word is 64 UI of strobe, and words are at least 32 UI apart
  localparam int WORD_UI = 64;
  localparam int MIN_GAP_UI = 32;
  localparam int MAX_STALL_CYCLES = 4;

  // Maximum number of clk cycles from the last UI of a word to its output,
  // including the queue crossing and a consumer stall
  localparam int MAX_DELIVERY_CYCLES = 16;

  ////////////
  // Clocks //
  ////////////
  logic [2:0] rises;
  logic clk_has_ticked, slip;
  logic [3:0] cycles_since_slip;
  logic [1:0] clk_rises_since_rx, rx_rises_since_clk;
  sideband_clocks_props u_clocks (
    .clk, .rx_clk, .rst, .rises, .clk_has_ticked, .slip, .cycles_since_slip, .clk_rises_since_rx,
    .rx_rises_since_clk);

  //////////////////////////////
  // Remote model in RAW mode //
  //////////////////////////////
  // Number of UI before the current one with the same strobe level. The
  // register has no reset and starts with any value, as the remote does not
  // reset together with the local die.
  logic [7:0] ui_since_strobe_change;
  always_ff @(posedge rx_clk) begin
    ui_since_strobe_change <=
      rx_en_in != rx_en ? '0 : ui_since_strobe_change + (ui_since_strobe_change != 8'hff);
  end

  // 1 ms of pattern that the remote sends is not a whole number of
  // iterations, and a timeout or reset of the remote also cuts a word short. So
  // a word may stop after any UI, and the shortest gap may follow it.
  assume_link_deserializer_word_ends_after_64_ui: assume property (@(posedge rx_clk)
    rx_en && ui_since_strobe_change >= 8'(WORD_UI - 1) |-> !rx_en_in);

  assume_link_deserializer_min_gap_between_words: assume property (@(posedge rx_clk)
    !rx_en && ui_since_strobe_change < 8'(MIN_GAP_UI - 1) |-> !rx_en_in);

  // Data Lane is held low together with the clock
  assume_link_deserializer_data_low_without_strobe: assume property (@(posedge rx_clk)
    !rx_en_in |-> !rx_data_in);

  // Only RAW mode is checked here, without a flush, as in SBINIT
  assume_link_deserializer_raw_mode: assume property (@(posedge clk) !rx_packet);

  // Mode register has no reset, and a capture can occur before any clk edge
  assume_link_deserializer_raw_mode_at_capture: assume property (@(negedge rx_clk) !rx_packet);

  assume_link_deserializer_no_flush_requested: assume property (@(posedge clk) !flush_in);

  // Consumer accepts a word within a few cycles
  logic [2:0] stall_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) stall_cycles <= '0;
    else stall_cycles <= rx_valid && !rx_ready ? stall_cycles + 3'd1 : '0;
  end

  assume_link_deserializer_consumer_accepts_in_time: assume property (@(posedge clk)
    stall_cycles >= 3'(MAX_STALL_CYCLES) |-> rx_ready);

  // One word that starts after the local reset is tracked. The choice is free,
  // so the rules hold for every such word.
  // The remote was inside a word when the local reset ended. Such a word is
  // never tracked.
  logic is_first_ui, reset_was_inside_word;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      is_first_ui <= 1'b1;
      reset_was_inside_word <= 1'b0;
    end else begin
      is_first_ui <= 1'b0;
      if (is_first_ui && rx_en) reset_was_inside_word <= 1'b1;
    end
  end

  wire word_starts = rx_en_in && !rx_en;

  // Remote cut its last word short, and whether it did so after half of the
  // UI
  logic previous_word_cut_short, previous_word_cut_at_half;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) {previous_word_cut_short, previous_word_cut_at_half} <= '0;
    else if (rx_en_in) {previous_word_cut_short, previous_word_cut_at_half} <= '0;
    else if (rx_en) begin
      previous_word_cut_short <= ui_since_strobe_change < 8'(WORD_UI - 1);
      previous_word_cut_at_half <= ui_since_strobe_change == 8'(WORD_UI / 2 - 1);
    end
  end
  logic tracking_started, tracking_word, tracked_word_sent, tracked_after_short_word,
    tracked_after_half_word;
  logic [6:0] tracked_bit_count;
  logic [63:0] tracked_word;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      tracking_started <= 1'b0;
      tracking_word <= 1'b0;
      tracked_word_sent <= 1'b0;
      tracked_bit_count <= '0;
      tracked_word <= '0;
      {tracked_after_short_word, tracked_after_half_word} <= '0;
    end else if (!tracking_started && pick && word_starts) begin
      {tracked_after_short_word, tracked_after_half_word} <=
        {previous_word_cut_short, previous_word_cut_at_half};
      tracking_started <= 1'b1;
      tracking_word <= 1'b1;
      tracked_bit_count <= 7'd1;
      tracked_word <= 64'(rx_data_in);
    end else if (tracking_word && rx_en_in) begin
      tracked_word[tracked_bit_count[5:0]] <= rx_data_in;
      tracked_bit_count <= tracked_bit_count + 7'd1;
    end else if (tracking_word) begin
      tracking_word <= 1'b0;

      // Word that was cut short is no longer tracked, and another one may be
      if (tracked_bit_count == 7'(WORD_UI)) tracked_word_sent <= 1'b1;
      else tracking_started <= 1'b0;
    end
  end

  // Tracked word is received complete, marked as RAW and with the other
  // bits zero
  wire out_accepted = rx_valid && rx_ready;
  wire tracked_word_matches = out_accepted && rx_bits == {64'd0, tracked_word} && !rx_invalid &&
                   !rx_out_packet;
  logic tracked_word_seen;
  logic [5:0] cycles_since_tracked_word_sent;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      tracked_word_seen <= 1'b0;
      cycles_since_tracked_word_sent <= '0;
    end else if (tracked_word_sent) begin
      if (tracked_word_matches) tracked_word_seen <= 1'b1;
      if (cycles_since_tracked_word_sent != 6'h3f) begin
        cycles_since_tracked_word_sent <= cycles_since_tracked_word_sent + 6'd1;
      end
    end
  end

  assert_link_deserializer_raw_word_received: assert property (@(posedge clk)
    tracked_word_sent && !tracked_word_seen |->
      cycles_since_tracked_word_sent < 6'(MAX_DELIVERY_CYCLES));

  cover_link_deserializer_raw_word_received: cover property (@(posedge clk)
    tracked_word_sent && tracked_word_matches);

  // Same after a word that the local reset cut short
  cover_link_deserializer_raw_word_received_after_reset_in_word: cover property (@(posedge clk)
    reset_was_inside_word && tracked_word_sent && tracked_word_matches);

  // Same after a word that the remote cut short, at any UI and at half of
  // the word
  cover_link_deserializer_raw_word_received_after_short_word: cover property (@(posedge clk)
    tracked_after_short_word && tracked_word_sent && tracked_word_matches);

  cover_link_deserializer_raw_word_received_after_half_word: cover property (@(posedge clk)
    tracked_after_half_word && tracked_word_sent && tracked_word_matches);

  // Helpers, proven like all other rules, that relate the position of the
  // remote in its word to the capture of the deserializer.
  //
  // Bit was captured since the reset. Captures occur on the falling edge of
  // the strobe.
  logic bit_capture_seen;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) bit_capture_seen <= 1'b0;
    else if (rx_en) bit_capture_seen <= 1'b1;
  end

  // Word started after the local reset, so every word since then is received
  // from its first bit
  logic word_start_seen;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) word_start_seen <= 1'b0;
    else if (word_starts) word_start_seen <= 1'b1;
  end

  wire [6:0] capture_index = des.framingArmed ? 7'd0 : des.counter;
  wire [6:0] captured_bit_count = 7'(6'(ui_since_strobe_change + !rx_clk));

  assert_link_deserializer_inv_framing_armed_before_first_bit: assert property (@(posedge clk)
    !bit_capture_seen |-> des.framingArmed);

  assert_link_deserializer_inv_capture_index_matches_ui: assert property (@(posedge clk)
    word_start_seen && rx_en |-> capture_index == captured_bit_count);

  assert_link_deserializer_inv_gap_count_consistent: assert property (@(posedge clk)
    word_start_seen && !rx_en && !previous_word_cut_short |-> capture_index == 7'd0);

  assert_link_deserializer_inv_capture_index_zero_after_min_gap: assert property (@(posedge clk)
    !rx_en && ui_since_strobe_change >= 8'(MIN_GAP_UI - 1) |-> capture_index == 7'd0);

  // Within a word an activity bit changes in every UI, so the gap count stays
  // low, or stays expired from the gap before.
  // This is shown in three steps. The count of the bits on the Lane changes in
  // nearly every clk cycle. So once a change has passed the synchronizer, its
  // stages and the sample after them are never all equal, and the gap count
  // cannot exceed two.
  wire [2:0] activity_stage_1 = {des.activitySync_REG_6, des.activitySync_REG_3,
                      des.activitySync_REG};
  wire [2:0] activity_stage_2 = {des.activitySync_REG_7, des.activitySync_REG_4,
                      des.activitySync_REG_1};
  wire activity_change_after_stage_1 = activity_stage_1 != activity_stage_2;
  wire activity_change_after_stage_2 = activity_stage_2 != des.activitySync;
  wire activity_change_after_stage_3 = des.activitySync != des.activityPrev;

  // Capture count at the last five clk edges. The count has six codes.
  logic [4:0][2:0] activity_history;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) activity_history <= '0;
    else activity_history <= {activity_history[3:0], des.rxActivity};
  end
  function automatic logic [2:0] gray_code_position(logic [2:0] gray_code);
    case (gray_code)
      3'b000: return 3'd0;
      3'b001: return 3'd1;
      3'b011: return 3'd2;
      3'b111: return 3'd3;
      3'b110: return 3'd4;
      3'b100: return 3'd5;
      default: return 3'd7;
    endcase
  endfunction
  logic [3:0] activity_step_is_one, activity_step_is_legal;
  for (genvar i = 0; i < 4; i++) begin : g_activity_step
    wire [2:0] previous_position = gray_code_position(activity_history[i+1]), current_position =
      gray_code_position(activity_history[i]);
    wire [2:0] position_step =
      current_position >= previous_position ? current_position - previous_position :
        current_position + 3'd6 - previous_position;
    assign activity_step_is_one[i] = position_step == 3'd1;
    assign activity_step_is_legal[i] =
      previous_position != 3'd7 && current_position != 3'd7 && position_step <= 3'd2;
  end
  function automatic logic is_bitwise_between(logic [2:0] value, logic [2:0] first_bound,
                                       logic [2:0] second_bound);
    return ((value ^ first_bound) & (value ^ second_bound)) == '0;
  endfunction
  logic [4:0] gap_count_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) gap_count_q <= 5'd16;
    else gap_count_q <= des.gapCounter;
  end
  wire gap_count_expired_q = gap_count_q == 5'd15;

  // clk edges since the capture count changed. The synchronizer stages settle
  // within four edges, and the gap count follows from there.
  logic [7:0] cycles_since_activity_change;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_activity_change <= '1;
    else if (des.rxActivity != activity_history[0]) cycles_since_activity_change <= '0;
    else if (cycles_since_activity_change != '1) begin
      cycles_since_activity_change <= cycles_since_activity_change + 8'd1;
    end
  end
  for (genvar i = 1; i < 5; i++) begin : g_activity_history
    assert_link_deserializer_inv_activity_history_stable: assert property (@(posedge clk)
      cycles_since_activity_change >= 8'(i) |-> activity_history[i] == activity_history[0]);
  end

  assert_link_deserializer_inv_stable_time_gap_count_consistent: assert property (@(posedge clk)
    des.gapCounter == 5'd16 || 8'(des.gapCounter) + 8'd5 >= cycles_since_activity_change);

  assert_link_deserializer_inv_gap_count_bounded: assert property (@(posedge clk)
    des.gapCounter <= 5'd16);

  assert_link_deserializer_inv_stable_time_bounded_at_expiry: assert property (@(posedge clk)
    gap_count_expired_q |-> cycles_since_activity_change <= 8'd22);

  // Once the stages have settled, the last change has restarted the gap count.
  // The count cannot expire again without the pulse that makes the next word
  // start at bit 0.
  wire activity_is_settled =
    bit_capture_seen && des.rxActivity == activity_history[0] &&
      cycles_since_activity_change >= 8'd5;

  assert_link_deserializer_inv_stable_gap_count_restarted: assert property (@(posedge clk)
    activity_is_settled && cycles_since_activity_change < 8'd19 |-> 8'(des.gapCounter) + 8'd3 <=
      cycles_since_activity_change);

  assert_link_deserializer_inv_stable_framing_armed: assert property (@(posedge clk)
    activity_is_settled && des.gapCounter == 5'd16 && !gap_count_expired_q |->
      des.framingArmed);

  // No activity bit changes in a gap after its first UI, and the length of the
  // gap grows with the clock of the remote
  logic [7:0] ui_since_strobe_change_q;
  always_ff @(posedge clk) ui_since_strobe_change_q <= ui_since_strobe_change;

  assert_link_deserializer_inv_gap_activity_stable: assert property (@(posedge clk)
    !rx_en && ui_since_strobe_change >= 8'd3 |-> des.rxActivity == activity_history[0]);

  assert_link_deserializer_inv_gap_length_matches_remote_clock: assert property (@(posedge clk)
    !rx_en && ui_since_strobe_change >= 8'd3 && ui_since_strobe_change != 8'hff &&
        clk_has_ticked |->
      ui_since_strobe_change == ui_since_strobe_change_q + 8'(rises));

  // Clock slip costs one clk cycle and the next slip is at least eight cycles
  // later, so a gap of the remote is nearly as long in clk cycles. This rule
  // keeps that balance.
  wire [7:0] cycles_until_slip_allowed =
    slip ? 8'd0 : cycles_since_slip > 4'd8 ? 8'd8 : 8'(cycles_since_slip);

  assert_link_deserializer_inv_stable_time_covers_remote_gap: assert property (@(posedge clk)
    bit_capture_seen && !rx_en && ui_since_strobe_change < 8'd64 &&
      ui_since_strobe_change > cycles_since_activity_change |->
        12'd8 * (12'(ui_since_strobe_change) - 12'(cycles_since_activity_change)) +
          12'(cycles_until_slip_allowed) <= 12'(cycles_since_activity_change) + 12'd32);

  assert_link_deserializer_inv_stable_time_min_in_gap: assert property (@(posedge clk)
    !rx_en && ui_since_strobe_change >= 8'(MIN_GAP_UI - 3) && bit_capture_seen |->
      cycles_since_activity_change >= 8'd23);

  assert_link_deserializer_inv_activity_steps_legal: assert property (
      @(posedge clk) &activity_step_is_legal
  );

  // Count changes by one except at a slip, and slips are far apart. The
  // oldest step may still belong to the gap.
  assert_link_deserializer_inv_activity_steps_by_one: assert property (@(posedge clk)
    word_start_seen && rx_en && des.gapCounter != 5'd16 |->
      $countones(~activity_step_is_one[2:0]) <= 1);

  assert_link_deserializer_inv_activity_stages_in_order: assert property (@(posedge clk)
    is_bitwise_between(activity_stage_1, activity_history[0], activity_history[1]) &&
    is_bitwise_between(activity_stage_2, activity_history[1], activity_history[2]) &&
    is_bitwise_between(des.activitySync, activity_history[2], activity_history[3]) &&
    is_bitwise_between(des.activityPrev, activity_history[3], activity_history[4]));

  assert_link_deserializer_inv_activity_zero_before_first_bit: assert property (@(posedge clk)
    !bit_capture_seen |-> des.gapCounter == 5'd16 && !gap_count_expired_q &&
      {des.rxActivity, activity_history, des.activityPrev, activity_stage_1, activity_stage_2} ==
        '0);

  // First change of a word takes a few cycles to pass the synchronizer
  assert_link_deserializer_inv_activity_stable_at_word_start: assert property (@(posedge clk)
    word_start_seen && rx_en && ui_since_strobe_change < 8'd2 |->
      activity_history[2] == activity_history[4] && activity_history[3] == activity_history[4]);

  assert_link_deserializer_inv_gap_count_idle_at_word_start: assert property (@(posedge clk)
    word_start_seen && rx_en && ui_since_strobe_change < 8'd2 |-> des.gapCounter == 5'd16);

  assert_link_deserializer_inv_activity_change_visible_in_word: assert property (@(posedge clk)
    word_start_seen && rx_en && des.gapCounter != 5'd16 |->
      activity_change_after_stage_1 || activity_change_after_stage_2 ||
        activity_change_after_stage_3);

  assert_link_deserializer_inv_gap_count_low_after_change: assert property (@(posedge clk)
    word_start_seen && rx_en && des.gapCounter != 5'd16 |->
      des.gapCounter + 5'(!activity_change_after_stage_3) +
        5'(!activity_change_after_stage_3 && !activity_change_after_stage_2) <= 5'd2);

  assert_link_deserializer_inv_gap_count_low_in_word: assert property (@(posedge clk)
    word_start_seen && rx_en |-> des.gapCounter <= 5'd8 || des.gapCounter == 5'd16);

  // Gap count expires well within the 32 UI, so no pulse is left that
  // re-arms the framing in the next word. A slip can hide the last UI of the
  // gap from clk.
  assert_link_deserializer_inv_gap_count_expired_before_word: assert property (@(posedge clk)
    !rx_en && ui_since_strobe_change >= 8'(MIN_GAP_UI - 3) && bit_capture_seen |->
      des.gapCounter == 5'd16 && !gap_count_expired_q);

  assert_link_deserializer_inv_no_gap_expiry_in_word: assert property (@(posedge clk)
    word_start_seen && rx_en |-> !gap_count_expired_q);

  // RAW words end at 64 bits once the opcode bits are captured, and containment
  // never applies in RAW mode
  assert_link_deserializer_inv_raw_word_length: assert property (@(posedge clk)
    word_start_seen && (rx_en ? captured_bit_count > 7'd5 : !previous_word_cut_short) |->
      des.maxBits == 7'd63);

  assert_link_deserializer_inv_capture_not_contained: assert property (
      @(posedge clk) !des.rxContained
  );

  assert_link_deserializer_inv_packet_length_legal: assert property (@(posedge clk)
    des.maxBits == 7'd63 || des.maxBits == 7'd127);

  assert_link_deserializer_inv_raw_mode_after_word_start: assert property (@(posedge clk)
    word_start_seen |-> !des.packetMode);

  // Capture keeps pace with the Lane, and the bit on the Lane is the
  // recorded one for this UI. So the bits captured of the tracked word are the
  // ones that the remote sent. This is checked at every time step, as every
  // capture occurs between clk edges.
  wire [63:0] captured_bits_mask = (64'd1 << captured_bit_count) - 64'd1;
  always_comb begin
    if (!rst) begin
      assert_link_deserializer_inv_capture_counter_matches_ui: assert (
        !(word_start_seen && rx_en) || capture_index == captured_bit_count);

      assert_link_deserializer_inv_capture_position_matches_ui: assert (
        !(tracking_word && rx_en) || tracked_bit_count == 7'(ui_since_strobe_change) + 7'd1);

      assert_link_deserializer_inv_capture_lane_matches_word: assert (
        !(tracking_word && rx_en) || rx_data == tracked_word[ui_since_strobe_change[5:0]]);

      assert_link_deserializer_inv_capture_data_matches_word: assert (
        !(tracking_word && rx_en) ||
          (des.dataReg[63:0] & captured_bits_mask) == (tracked_word & captured_bits_mask));
    end
  end

  ////////////////////////////
  // Crossing queue helpers //
  ////////////////////////////
  logic [5:0] captures_since_reset, clk_cycles_since_reset;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) captures_since_reset <= '0;
    else if (rx_en && captures_since_reset != 6'h3f) begin
      captures_since_reset <= captures_since_reset + 6'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) clk_cycles_since_reset <= '0;
    else if (clk_cycles_since_reset != 6'h3f) begin
      clk_cycles_since_reset <= clk_cycles_since_reset + 6'd1;
    end
  end

  // Word is delivered only if it was received complete, so the bits of a word
  // cut short are never delivered. At most one word is in the queue. The local
  // reset may end inside the first UI of a word, and such a word may be
  // accepted or not.
  logic complete_word_toggle, output_word_toggle;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) complete_word_toggle <= 1'b0;
    else if (rx_en && ui_since_strobe_change == 8'(WORD_UI - 1) && captures_since_reset == 6'h3f &&
             (word_start_seen ||
              des.rxQueue.io_enq_valid && des.rxQueue.io_enq_ready)) begin
      complete_word_toggle <= !complete_word_toggle;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) output_word_toggle <= 1'b0;
    else if (out_accepted) output_word_toggle <= !output_word_toggle;
  end

  // Word that ends early in RAW mode is not reported as a lost packet, as the
  // pattern of SBINIT may stop anywhere
  assert_link_deserializer_no_raw_word_reported_lost: assert property (
      @(posedge clk) !rx_packet_lost
  );

  assert_link_deserializer_no_unsent_word_received: assert property (@(posedge clk)
    rx_valid |-> complete_word_toggle != output_word_toggle);

  wire queue_source_is_up = des.rxQueue.source.io_async_safe_widx_valid;
  wire queue_sink_is_up = des.rxQueue.sink.io_async_safe_ridx_valid;
  wire queue_source_is_ready = des.rxQueue.source.sink_ready;
  wire queue_sink_is_ready = des.rxQueue.sink.source_ready;
  wire [1:0] queue_write_index = des.rxQueue.source.widx_widx_bin;
  wire [1:0] queue_read_index = des.rxQueue.sink.ridx_ridx_bin;
  wire [1:0] queue_entry_count = queue_write_index - queue_read_index;
  wire queue_is_empty = queue_entry_count == 2'd0 &&
    des.rxQueue.source.widx_gray == des.rxQueue.sink.ridx_gray &&
    des.rxQueue.source._ridx_ridx_gray_io_q ==
      des.rxQueue.source.widx_gray &&
    des.rxQueue.sink._widx_widx_gray_io_q == des.rxQueue.sink.ridx_gray &&
    !des.rxQueue.sink.valid_reg;

  // Reset handshake of each side completes a few of its own edges after
  // that of the other side, and both complete well within the first tracked
  // word
  assert_link_deserializer_inv_queue_clock_ratio_bounded: assert property (@(posedge clk)
    captures_since_reset != 6'h3f |->
      {1'b0, clk_cycles_since_reset, 1'b0} + 8'd3 >= {2'b0, captures_since_reset});

  // Each side leaves reset within eight of its own edges, and is ready within
  // eight more once the other side has left reset
  logic [5:0] captures_since_sink_up, clk_cycles_since_source_up;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) captures_since_sink_up <= '0;
    else if (rx_en && queue_sink_is_up && captures_since_sink_up != 6'h3f) begin
      captures_since_sink_up <= captures_since_sink_up + 6'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) clk_cycles_since_source_up <= '0;
    else if (queue_source_is_up && clk_cycles_since_source_up != 6'h3f) begin
      clk_cycles_since_source_up <= clk_cycles_since_source_up + 6'd1;
    end
  end

  assert_link_deserializer_inv_queue_source_out_of_reset: assert property (@(posedge clk)
    captures_since_reset >= 6'd8 |-> queue_source_is_up);

  assert_link_deserializer_inv_queue_sink_out_of_reset: assert property (@(posedge clk)
    clk_cycles_since_reset >= 6'd8 |-> queue_sink_is_up);

  assert_link_deserializer_inv_queue_source_ready: assert property (@(posedge clk)
    captures_since_sink_up >= 6'd8 |-> queue_source_is_ready);

  assert_link_deserializer_inv_queue_sink_ready: assert property (@(posedge clk)
    clk_cycles_since_source_up >= 6'd8 |-> queue_sink_is_ready);

  // Neither side is far ahead of the other
  assert_link_deserializer_inv_queue_captures_out_of_reset: assert property (@(posedge clk)
    captures_since_reset != 6'h3f |-> {1'b0, captures_since_reset} <=
      {1'b0, captures_since_sink_up} + 7'd22);

  assert_link_deserializer_inv_queue_clk_cycles_out_of_reset: assert property (@(posedge clk)
    captures_since_reset != 6'h3f |-> {2'b0, captures_since_reset} <=
      {1'b0, clk_cycles_since_source_up, 1'b0} + 8'd14);

  assert_link_deserializer_inv_queue_operational_before_word_end: assert property (@(posedge clk)
    word_start_seen && (rx_en ? captured_bit_count >= 7'd40 : !previous_word_cut_short) |->
      queue_source_is_up && queue_sink_is_up && queue_source_is_ready && queue_sink_is_ready);

  // 64th capture of any word finds the queue empty, and the word is
  // accepted
  assert_link_deserializer_inv_queue_empty_before_word_end: assert property (@(posedge clk)
    word_start_seen && rx_en && captured_bit_count >= 7'd40 |->
      queue_is_empty && des.rxQueue.source.ready_reg);

  assert_link_deserializer_inv_queue_accepts_each_word: assert property (@(negedge rx_clk)
    word_start_seen && rx_en && ui_since_strobe_change == 8'd63 |->
      des.rxQueue.io_enq_valid && des.rxQueue.io_enq_ready);

  assert_link_deserializer_inv_queue_accepts_tracked_word: assert property (@(negedge rx_clk)
    tracking_word && rx_en && ui_since_strobe_change == 8'd63 |->
      des.rxQueue.io_enq_valid && des.rxQueue.io_enq_ready &&
      des.rxQueue.io_enq_bits[128:0] == {65'd0, tracked_word});

  ////////////////////////
  // Queue path helpers //
  ////////////////////////
  // The strobe stops with a word, so the source side of the queue is stable
  // while the word crosses, and the word has left long before the next one
  // ends. These rules are checked at every time step, like the captures.
  wire queue_is_operational =
    queue_source_is_up && queue_sink_is_up && queue_source_is_ready && queue_sink_is_ready;
  wire queue_word_accepted = rx_en && des.rxQueue.io_enq_valid && des.rxQueue.io_enq_ready;
  logic enqueue_toggle, enqueue_toggle_q;
  logic [4:0] cycles_since_enqueue_q;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) enqueue_toggle <= 1'b0;
    else if (queue_word_accepted) enqueue_toggle <= !enqueue_toggle;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      enqueue_toggle_q <= 1'b0;
      cycles_since_enqueue_q <= 5'h1f;
    end else begin
      enqueue_toggle_q <= enqueue_toggle;
      cycles_since_enqueue_q <=
        enqueue_toggle != enqueue_toggle_q ? 5'd1 :
          cycles_since_enqueue_q + 5'(cycles_since_enqueue_q != 5'h1f);
    end
  end
  wire [4:0] cycles_since_enqueue =
    enqueue_toggle != enqueue_toggle_q ? 5'd0 : cycles_since_enqueue_q;

  // Write pointer in the synchronizer to clk. The first register may sample
  // the pointer one edge late, so it holds the pointer of one or two edges ago.
  wire [1:0] write_gray = des.rxQueue.source.widx_gray;
  wire [1:0] read_gray = des.rxQueue.sink.ridx_gray;
  logic [1:0] write_gray_q, write_gray_q2;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      write_gray_q <= '0;
      write_gray_q2 <= '0;
    end else begin
      write_gray_q <= write_gray;
      write_gray_q2 <= write_gray_q;
    end
  end
  wire [1:0] write_gray_sync_2 = {des.rxQueue.sink.widx_widx_gray.output_chain_1.sync_2,
                   des.rxQueue.sink.widx_widx_gray.output_chain.sync_2};
  wire [1:0] write_gray_sync_1 = {des.rxQueue.sink.widx_widx_gray.output_chain_1.sync_1,
                   des.rxQueue.sink.widx_widx_gray.output_chain.sync_1};
  wire [1:0] write_gray_sync_0 = {des.rxQueue.sink.widx_widx_gray.output_chain_1.sync_0,
                   des.rxQueue.sink.widx_widx_gray.output_chain.sync_0};
  wire queue_has_word = queue_entry_count != 2'd0;
  wire queue_output_valid = des.rxQueue.sink.valid_reg;
  wire [130:0] queue_output_entry = ^read_gray ? des.rxQueue.source.mem_1
                              : des.rxQueue.source.mem_0;

  // Captures since the last change of the read pointer. The pointer changes
  // only when a word leaves the queue. So it is stable within the next word,
  // and has crossed back to the source side long before.
  logic [1:0] read_gray_q;
  logic [6:0] captures_since_read_change;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) begin
      read_gray_q <= '0;
      captures_since_read_change <= '0;
    end else if (rx_en) begin
      read_gray_q <= read_gray;
      captures_since_read_change <=
        read_gray != read_gray_q ? '0 :
          captures_since_read_change + 7'(captures_since_read_change != '1);
    end
  end

  assert_link_deserializer_inv_queue_read_pointer_stable_in_word: assert property (@(posedge clk)
    word_start_seen && rx_en && ui_since_strobe_change >= 8'd2 && ui_since_strobe_change < 8'd63 |->
      read_gray == read_gray_q &&
        {1'b0, captures_since_read_change} + 8'd2 >= ui_since_strobe_change);

  // Strobe is idle after a word for longer than the word takes to cross
  wire strobe_idle_covers_crossing =
    !rx_en ? 9'(ui_since_strobe_change) + 9'd1 <=
      {3'd0, cycles_since_enqueue, 1'b0} + 9'(rx_rises_since_clk) :
        ui_since_strobe_change == 8'd63 && !rx_clk &&
          cycles_since_enqueue <= 5'(clk_rises_since_rx);

  // Pointer advances by one register per edge, and never moves back
  wire write_gray_crosses_in_order =
    write_gray_q == (cycles_since_enqueue < 5'd1 ? read_gray : write_gray) &&
      write_gray_q2 == (cycles_since_enqueue < 5'd2 ? read_gray : write_gray) &&
    (write_gray_sync_2 == write_gray_q || write_gray_sync_2 == write_gray_q2) &&
    (write_gray_sync_1 == write_gray_sync_2 ||
      (write_gray_sync_1 == read_gray && cycles_since_enqueue < 5'd3)) &&
    (write_gray_sync_1 == write_gray || write_gray_sync_1 == read_gray) &&
      (write_gray_sync_1 == read_gray || cycles_since_enqueue >= 5'd2) &&
    (write_gray_sync_0 == write_gray_sync_1 ||
      (write_gray_sync_0 == read_gray && cycles_since_enqueue < 5'd4)) &&
    (write_gray_sync_0 == read_gray || cycles_since_enqueue >= 5'd3);
  wire [1:0] read_gray_sync_2 = {des.rxQueue.source.ridx_ridx_gray.output_chain_1.sync_2,
                   des.rxQueue.source.ridx_ridx_gray.output_chain.sync_2};
  wire [1:0] read_gray_sync_1 = {des.rxQueue.source.ridx_ridx_gray.output_chain_1.sync_1,
                   des.rxQueue.source.ridx_ridx_gray.output_chain.sync_1};
  wire [1:0] read_gray_sync_0 = {des.rxQueue.source.ridx_ridx_gray.output_chain_1.sync_0,
                   des.rxQueue.source.ridx_ridx_gray.output_chain.sync_0};

  // Word is presented one edge after its pointer has crossed, and stays
  // valid until it is accepted
  wire queue_output_on_time =
    queue_output_valid ?
      write_gray_sync_0 == write_gray && cycles_since_enqueue >= 5'd4 && cycles_since_enqueue <=
        5'd5 + 5'(stall_cycles) : cycles_since_enqueue < 5'd5 && stall_cycles == '0;

  logic tracked_word_enqueued;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) tracked_word_enqueued <= 1'b0;
    else if (tracking_word && rx_en && ui_since_strobe_change == 8'd63) begin
      tracked_word_enqueued <= 1'b1;
    end
  end

  always_comb begin
    if (!rst) begin
      assert_link_deserializer_inv_crossing_stall_bounded: assert (
        stall_cycles <= 3'(MAX_STALL_CYCLES));

      // Counts are arbitrary until each clock had its first rising edge
      assert_link_deserializer_inv_crossing_clock_ratio_bounded: assert (
        (captures_since_reset <= 6'd1 || rx_rises_since_clk <= 2'd2) &&
          (clk_cycles_since_reset == '0 || clk_rises_since_rx <= 2'd2));

      assert_link_deserializer_inv_crossing_queue_operational: assert (
        captures_since_reset < 6'd40 || queue_is_operational);

      assert_link_deserializer_inv_crossing_min_clk_cycles: assert (
        captures_since_reset < 6'd40 || clk_cycles_since_reset >= 6'd10);

      // Only the 64th capture of a word can put a word into the queue
      assert_link_deserializer_inv_crossing_capture_index_bounded: assert (
        captures_since_reset == 6'h3f || capture_index <= 7'(captures_since_reset));

      assert_link_deserializer_inv_crossing_index_in_cut_word: assert (
        !(rx_en && !word_start_seen) ||
          (ui_since_strobe_change > 8'd63 ? captures_since_reset <= 6'd1 :
            capture_index <= 7'(ui_since_strobe_change) + 7'(!rx_clk)));

      assert_link_deserializer_inv_crossing_enqueue_only_at_word_end: assert (
        !(rx_en && rx_clk && des.rxQueue.io_enq_valid) ||
          (ui_since_strobe_change == 8'd63 && captures_since_reset >= 6'd63));

      assert_link_deserializer_inv_crossing_pointers_gray_coded: assert (
        write_gray == {queue_write_index[1], ^queue_write_index} &&
          read_gray == {queue_read_index[1], ^queue_read_index});

      // Queue is empty, or holds one word that is about to leave
      assert_link_deserializer_inv_crossing_steps_in_order: assert (
        !queue_has_word ?
          write_gray_q == write_gray && write_gray_q2 == write_gray &&
            write_gray_sync_2 == write_gray && write_gray_sync_1 == write_gray &&
            write_gray_sync_0 == write_gray && !queue_output_valid && stall_cycles == '0 :
              queue_entry_count == 2'd1 && captures_since_reset == 6'h3f &&
                strobe_idle_covers_crossing && write_gray_crosses_in_order && queue_output_on_time);

      // Nothing is read from the queue within a word, so the read pointer has
      // returned within four captures, as the first register may sample it one
      // capture late. The queue then has room by the 41st capture, and the word
      // ends at its 64th.
      assert_link_deserializer_inv_crossing_read_pointer_returned: assert (
        !(word_start_seen && rx_en) ||
          ((captured_bit_count < 7'd2 || read_gray_sync_2 == read_gray) &&
            (captured_bit_count < 7'd3 || read_gray_sync_1 == read_gray) &&
              (captured_bit_count < 7'd4 || read_gray_sync_0 == read_gray)));

      assert_link_deserializer_inv_crossing_queue_has_room: assert (
        !(word_start_seen && rx_en && captured_bit_count >= 7'd41) || des.rxQueue.io_enq_ready);

      assert_link_deserializer_inv_crossing_raw_mode_held: assert (
        !des.packetMode && !des.rxContained);

      assert_link_deserializer_inv_crossing_word_ends_at_64_bits: assert (
        !(word_start_seen && rx_en && captured_bit_count > 7'd5) || des.maxBits == 7'd63);

      assert_link_deserializer_inv_crossing_busy_until_word_leaves: assert (
        queue_has_word == (complete_word_toggle != output_word_toggle));

      assert_link_deserializer_inv_crossing_output_matches_entry: assert (
        !(queue_has_word && queue_output_valid) ||
          {rx_out_packet, rx_bits} == queue_output_entry[128:0]);

      assert_link_deserializer_inv_crossing_enqueue_at_word_end: assert (
        !(tracked_word_enqueued && !tracked_word_sent) ||
          (tracking_word && rx_en && ui_since_strobe_change == 8'd63 && !rx_clk));

      assert_link_deserializer_inv_crossing_tracked_word_offered: assert (
         !(tracking_word && rx_en && rx_clk && ui_since_strobe_change == 8'd63) ||
           (queue_word_accepted && des.rxQueue.io_enq_bits[128:0] == {65'd0, tracked_word}));

      assert_link_deserializer_inv_crossing_entry_is_tracked_word: assert (
        !(tracked_word_enqueued && !tracked_word_seen) ||
          (queue_has_word && queue_output_entry[128:0] == {65'd0, tracked_word}));

      assert_link_deserializer_inv_crossing_ages_consistent: assert (
        !(tracked_word_enqueued && !tracked_word_seen) || cycles_since_tracked_word_sent <=
          6'(cycles_since_enqueue));

      assert_link_deserializer_inv_crossing_tracked_word_enqueued: assert (
        !tracked_word_sent || tracked_word_enqueued);
    end
  end

endmodule

bind SidebandLinkDeserializerView sideband_link_deserializer_fv
  u_fv (.*);
