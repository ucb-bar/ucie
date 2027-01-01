// Checks the per Lane results that the receiving die returns in a Transmitter
// initiated D2C point test

module tx_d2c_responder_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic start,
  input logic [1:0] pattern_type,
  input logic done,
  input logic [N_LANES-1:0] rx_lane_mask,
  input logic detect_iterations,
  input logic tx_valid,
  input logic tx_ready,
  input logic [127:0] tx_data,
  input logic rx_valid,
  input logic [127:0] rx_data,
  input logic rx_ready,
  input logic pr_req_valid,
  input logic pr_req_ready,
  input logic pr_req_aggregate,
  input logic pr_req_consecutive,
  input logic pr_req_burst,
  input logic [15:0] pr_req_ui,
  input logic [15:0] pr_req_iterations,
  input logic [2:0] pr_req_idle_ui,
  input logic pr_done,
  input logic pr_resp_valid,
  input logic pr_resp_ready,
  input logic [N_LANES-1:0] pr_resp_lanes,
  input logic pr_resp_aggregate,
  input logic pr_resp_valid_lane,
  input logic pr_verdict_final
);
  default clocking @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] VALTRAIN = 2'd1;

  /////////////////
  // Environment //
  /////////////////
  // The host holds the pattern while start is asserted. It may deassert start
  // during a test, because the remote die may leave LINKSPEED with a test
  // unfinished.
  assume_d2c_responder_pattern_stable: assume property (
      start && $past(start) |-> $stable(pattern_type)
  );

  // Width changes only in an apply degrade step, never during a test
  assume_d2c_responder_lane_mask_stable: assume property (
      start && $past(start) |->
                                   $stable(rx_lane_mask)
  );

  // Reader host, as pattern_reader_cross proves it. The responder is reset
  // together with the LTSM, so no LTSM reset reaches the host.
  pattern_reader_host_props #(.HOST_IS_DUT(1'b0), .N_LANES(N_LANES)) u_pr_host (
    .clk, .rst, .ltsm_in_reset(1'b0), .req_valid(pr_req_valid),
    .req_ready(pr_req_ready), .done(pr_done), .resp_valid(pr_resp_valid),
    .resp_ready(pr_resp_ready), .resp_lanes(pr_resp_lanes),
    .resp_aggregate(pr_resp_aggregate), .resp_valid_lane(pr_resp_valid_lane),
    .verdict_final(pr_verdict_final));

  //////////////////
  // Results resp //
  //////////////////
  logic result_accepted;
  assign result_accepted = tx_valid && tx_ready && tx_data[4:0] == 5'b11011 &&
                           tx_data[21:14] == 8'h8A && tx_data[39:32] == 8'h03;

  // Lane whose Receiver is disabled has observed no pattern and must report a
  // fail. Otherwise the remote die would keep treating the Lane as working
  // after a width degrade.
  assert_d2c_responder_lane_results: assert property (
      result_accepted && pattern_type != VALTRAIN |->
        tx_data[64 +: N_LANES] == (pr_resp_lanes & rx_lane_mask) &&
        tx_data[127:64+N_LANES] == '0
  );

  // VALTRAIN tests only the Valid Lane, so every data Lane with an enabled
  // Receiver reports a pass
  assert_d2c_responder_valtrain_lane_results: assert property (
      result_accepted && pattern_type == VALTRAIN |->
        tx_data[64 +: N_LANES] == rx_lane_mask &&
        tx_data[127:64+N_LANES] == '0
  );

  assert_d2c_responder_valid_result: assert property (
      result_accepted |-> tx_data[45] == pr_resp_valid_lane
  );

  // Cumulative result comes from the reader, and the redundant Lane bits
  // are reserved on a Standard Package
  assert_d2c_responder_cumulative_result: assert property (
      result_accepted |-> tx_data[44] == pr_resp_aggregate &&
        tx_data[55:46] == '0 && tx_data[43:40] == '0
  );

  cover_d2c_responder_masked_lane: cover property (
      result_accepted && pattern_type != VALTRAIN &&
        |(pr_resp_lanes & ~rx_lane_mask)
  );

  cover_d2c_responder_valtrain_valid_fails: cover property (
      result_accepted && pattern_type == VALTRAIN && !tx_data[45]
  );

  cover_d2c_responder_only_valid_fails: cover property (
      result_accepted && pattern_type != VALTRAIN && !tx_data[45] &&
        &tx_data[64 +: N_LANES]
  );

  ////////////////////
  // Reader request //
  ////////////////////
  logic start_req_accepted, is_burst_q;
  logic [15:0] burst_count_q, idle_count_q, iteration_count_q;
  logic [2:0] data_pattern_q;
  assign start_req_accepted = rx_valid && rx_ready &&
      rx_data[4:0] == 5'b11011 &&
                              rx_data[21:14] == 8'h85 &&
                                  rx_data[39:32] == 8'h01;
  always_ff @(posedge clk) begin
    if (start_req_accepted) begin
      data_pattern_q <= rx_data[66:64];
      is_burst_q <= rx_data[74];
      burst_count_q <= rx_data[90:75];
      idle_count_q <= rx_data[106:91];
      iteration_count_q <= rx_data[122:107];
    end
  end

  // Receiver uses the burst length of the req if it can separate
  // consecutive bursts, and 0 for an unknown length otherwise. This requires
  // whole groups of Valid, and whole patterns for Per Lane ID. The idle time
  // must complete the last word, so that the next burst starts a new word. A
  // single burst has no idle time after it.
  function automatic logic [15:0] named_burst_ui(
      logic is_per_lane_id, logic [15:0] burst_count, logic [15:0] idle_count,
      logic [15:0] iteration_count);
    logic [31:0] ui_to_word_end;
    ui_to_word_end = (SER_RATIO - 32'(burst_count) % SER_RATIO) % SER_RATIO;
    return burst_count[2:0] == 3'd0 && !(is_per_lane_id && burst_count[3]) &&
           (32'(idle_count) >= ui_to_word_end ||
               iteration_count == 16'd1) ? burst_count : 16'd0;
  endfunction

  // Only the remote die determines whether its pattern has gaps
  assert_d2c_responder_burst_mode_from_req: assert property (pr_req_valid |->
    pr_req_burst == is_burst_q);

  // In Continuous mode the Burst Count is "the number of UI of transmission",
  // in whole frames, because a partial frame cannot be compared. A count of
  // less than one frame gives no length, so the length of the state applies.
  logic [15:0] state_length_ui, whole_frames_ui;
  assign state_length_ui = pattern_type == VALTRAIN ? 16'd1024 :
                           data_pattern_q == 3'd1 ? 16'd2048 : 16'd4096;
  logic is_per_lane_id;
  assign is_per_lane_id = pattern_type != VALTRAIN && data_pattern_q == 3'd1;
  assign whole_frames_ui = burst_count_q & (is_per_lane_id ? ~16'd15 : ~16'd7);

  assert_d2c_responder_length_from_req: assert property (
      pr_req_valid |-> pr_req_ui == (is_burst_q ?
        named_burst_ui(is_per_lane_id, burst_count_q, idle_count_q,
            iteration_count_q) :
        whole_frames_ui == '0 ? state_length_ui : whole_frames_ui)
  );

  // Debug pattern may be longer than the pattern of the state
  cover_d2c_responder_longer_debug_pattern: cover property (
      pr_req_valid && !is_burst_q && pr_req_ui > state_length_ui
  );
  for (genvar c = 1; 8 * c < SER_RATIO; c++) begin : g_partial_word
    cover_d2c_partial_word_burst_named: cover property (
        pr_req_valid && is_burst_q && pr_req_ui == 16'(8 * c) &&
        idle_count_q == 16'(SER_RATIO - 8 * c)
    );

    cover_d2c_partial_word_burst_refused: cover property (
        pr_req_valid && is_burst_q && burst_count_q == 16'(8 * c) &&
            pr_req_ui == '0 &&
        idle_count_q == 16'(SER_RATIO - 8 * c - 1)
    );
  end

  // Reader needs the number of bursts, as a lost burst would otherwise pass
  // as a gap
  assert_d2c_responder_iteration_count_from_req: assert property (
      pr_req_valid && is_burst_q |-> pr_req_iterations == iteration_count_q
  );

  // Idle Count gives the position in a group where the next burst starts
  assert_d2c_responder_idle_ui_from_req: assert property (
      pr_req_valid && is_burst_q |-> pr_req_idle_ui == idle_count_q[2:0]
  );

  cover_d2c_responder_single_burst: cover property (
      pr_req_valid && is_burst_q && iteration_count_q == 16'd1 &&
          idle_count_q == '0 &&
        pr_req_ui == 16'(SER_RATIO + 8)
  );

  // Only MBINIT.REPAIRMB requests 16 consecutive Per Lane ID iterations per
  // Lane
  assert_d2c_responder_consecutive_only_for_detection: assert property (
      pr_req_valid && pattern_type != VALTRAIN && data_pattern_q <= 3'd1 |->
        pr_req_consecutive == (detect_iterations && data_pattern_q == 3'd1) &&
        (pr_req_consecutive -> !pr_req_aggregate)
  );

  assert_d2c_responder_valtrain_not_consecutive: assert property (
      pr_req_valid && pattern_type == VALTRAIN |-> !pr_req_consecutive
  );

  cover_d2c_responder_detection_req: cover property (
      pr_req_valid && pr_req_consecutive
  );

  /////////////////////////////////
  // Start dropped during a test //
  /////////////////////////////////
  // Nothing of an abandoned test remains on the sideband or at the reader
  assert_d2c_responder_idle_after_start_drop: assert property (
      !start |=> !tx_valid && !pr_req_valid && !pr_done
  );

  assert_d2c_responder_window_closed_after_drop: assert property (
      !start |-> ##2 !u_pr_host.window_open
  );

  assert_d2c_responder_no_done_after_drop: assert property (!start |-> !done);

  // Next test starts with its own start req and gets its own window
  logic start_req_seen, window_opened;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {start_req_seen, window_opened} <= '0;
    else if (!start || done) begin
      {start_req_seen, window_opened} <= '0;
    end else begin
      if (start_req_accepted) start_req_seen <= 1'b1;
      if (pr_req_valid && pr_req_ready) window_opened <= 1'b1;
    end
  end

  assert_d2c_responder_sends_only_after_start_req: assert property (
      tx_valid |-> start_req_seen
  );

  assert_d2c_responder_result_after_own_window: assert property (
      result_accepted |-> window_opened
  );

  // start is dropped before a window, and with a window open. A whole test
  // follows the second.
  logic start_dropped_in_test;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) start_dropped_in_test <= 1'b0;
    else if (window_opened && !start) start_dropped_in_test <= 1'b1;
  end

  cover_d2c_responder_drop_before_window: cover property (
      start_req_seen && !window_opened && !start
  );

  cover_d2c_responder_done_after_drop: cover property (
      start_dropped_in_test && done
  );

  cover_d2c_responder_cumulative_fail: cover property (
      result_accepted && !tx_data[44]
  );
endmodule

bind TxD2CResponderView tx_d2c_responder_fv u_fv (.*);
