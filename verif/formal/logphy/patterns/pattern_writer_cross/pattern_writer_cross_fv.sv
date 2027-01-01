// Checks the pattern writer crossing. The writer is replaced by what
// pattern_writer proves about it, so only the crossing is checked here.

module pattern_writer_cross_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic tx_clk,
  input logic rst,
  input logic req_valid,
  input logic req_ready,
  input logic [1:0] req_type,
  input logic [48:0] req_mode,
  input logic complete,
  input logic ltsm_in_reset,
  input logic stopping,
  input logic sending,
  input logic tx_start,
  input logic [1:0] tx_type,
  input logic [48:0] tx_mode,
  input logic tx_ready,
  input logic tx_complete,
  input logic tx_stop,
  input logic tx_word_out,
  input logic [3:0] words_in_phy,
  input logic cross_arm,
  input logic [1:0] cross_type,
  input logic [48:0] cross_mode,
  input logic cross_complete,
  input logic cross_ack,
  input logic cross_stop,
  input logic cross_stopped,
  input logic cross_sending
);

  default disable iff (rst);

  // Synchronizer delay in edges of the receiving clock, for a Sync3 that is one
  // cycle late
  localparam int SYNC_LATENCY_EDGES = 4;

  //////////////////
  // Control side //
  //////////////////
  logic req_accepted;
  assign req_accepted = req_valid && req_ready;

  // Requests are numbered, so each start and completion on the writer side can
  // be matched to its host request. RESET ends a pending request.
  // req_ended_by_reset records such a RESET until the next request.
  // req_not_stopped records a request after which the writer has not been
  // stopped yet.
  logic [3:0] req_number;
  logic req_pending, req_ended_by_reset, req_not_stopped, cross_stop_q,
      stop_released;
  logic [1:0] accepted_type;
  logic [48:0] accepted_mode;
  assign stop_released = cross_stop_q && !cross_stop;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {req_not_stopped, cross_stop_q} <= '0;
    end else begin
      cross_stop_q <= cross_stop;
      req_not_stopped <= req_accepted || req_not_stopped && !stop_released;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      req_number <= '0;
      req_pending <= 1'b0;
      req_ended_by_reset <= 1'b0;
      accepted_type <= '0;
      accepted_mode <= '0;
    end else if (req_accepted) begin
      req_number <= req_number + 4'd1;
      req_pending <= 1'b1;
      req_ended_by_reset <= 1'b0;
      accepted_type <= req_type;
      accepted_mode <= req_mode;
    end else if (ltsm_in_reset) begin
      req_pending <= 1'b0;
      req_ended_by_reset <= req_ended_by_reset ||
          req_not_stopped && !stop_released;
    end else if (complete) begin
      req_pending <= 1'b0;
    end
  end

  // Every requester is reset with the LTSM, so there is no request in RESET
  // (link_training_sm `assert_link_training_no_writer_request_in_reset`)
  assume_pattern_writer_cross_no_req_in_reset: assume property (@(posedge clk)
    ltsm_in_reset |-> !req_valid);

  // Both clocks always continue. Only the rule that the host becomes ready
  // again needs this, as the host waits for a stopped tx_clk.
  assume_pattern_writer_cross_clk_keeps_rising: assume property (
      s_eventually clk
  );

  assume_pattern_writer_cross_clk_keeps_falling: assume property (
      s_eventually !clk
  );

  assume_pattern_writer_cross_tx_clk_keeps_rising: assume property (
      s_eventually tx_clk
  );

  assume_pattern_writer_cross_tx_clk_keeps_falling: assume property (
      s_eventually !tx_clk
  );

  //////////////////
  // Writer model //
  //////////////////
  logic tx_start_accepted;
  assign tx_start_accepted = tx_start && tx_ready;

  // High if the writer can run the request. The crossing does not use the
  // requested length, so this signal has no driver and is free.
  logic tx_acceptable;
  pattern_writer_engine_props #(.ENGINE_IS_DUT(1'b0)) u_writer (
    .clk(tx_clk), .rst, .start(tx_start), .ready(tx_ready),
    .complete(tx_complete), .stop(tx_stop), .acceptable(tx_acceptable));

  // Last pattern that the writer started, and the last that it finished. A
  // stop clears both, so every request either starts a pattern or is cleared,
  // and a number that has wrapped around never matches an old pattern.
  logic [3:0] started_number, completed_number;
  logic has_started, has_completed;
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) begin
      started_number <= '0;
      completed_number <= '0;
      has_started <= 1'b0;
      has_completed <= 1'b0;
    end else if (tx_stop) begin
      has_started <= 1'b0;
      has_completed <= 1'b0;
    end else begin
      if (tx_start_accepted) begin
        started_number <= req_number;
        has_started <= 1'b1;
      end
      if (tx_complete) begin
        completed_number <= started_number;
        has_completed <= 1'b1;
      end
    end
  end

  // High while the writer sends
  logic writer_busy;
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) writer_busy <= 1'b0;
    else if (tx_stop || tx_complete) writer_busy <= 1'b0;
    else if (tx_start_accepted) writer_busy <= 1'b1;
  end

  logic writer_started_req, writer_completed_req;
  assign writer_started_req = has_started && started_number == req_number;
  assign writer_completed_req = has_completed && completed_number == req_number;

  // Clock edges for which each side has waited for the other
  logic [2:0] edges_awaiting_start, edges_awaiting_complete;
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) edges_awaiting_start <= '0;
    else if (!req_pending || writer_started_req) edges_awaiting_start <= '0;
    else if (edges_awaiting_start != 3'h7) begin
      edges_awaiting_start <= edges_awaiting_start + 3'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) edges_awaiting_complete <= '0;
    else if (!writer_completed_req || !req_pending) begin
      edges_awaiting_complete <= '0;
    end else if (edges_awaiting_complete != 3'h7) begin
      edges_awaiting_complete <= edges_awaiting_complete + 3'd1;
    end
  end

  // Edges before this one at which each side has already sampled the current
  // level of the other. Neither level changes twice without a change of the
  // other, so no change is missed.
  logic stop_q, stopped_q;
  logic [2:0] tx_stop_stable_edges, stopped_stable_edges,
      tx_edges_since_stop_change, edges_since_stopped_change;
  assign tx_edges_since_stop_change = cross_stop == stop_q ?
      tx_stop_stable_edges : '0;
  assign edges_since_stopped_change = cross_stopped == stopped_q ?
      stopped_stable_edges : '0;
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) begin
      stop_q <= 1'b0;
      tx_stop_stable_edges <= '0;
    end else begin
      stop_q <= cross_stop;
      tx_stop_stable_edges <= tx_edges_since_stop_change == 3'h7 ?
          tx_edges_since_stop_change : tx_edges_since_stop_change + 3'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      stopped_q <= 1'b0;
      stopped_stable_edges <= '0;
    end else begin
      stopped_q <= cross_stopped;
      stopped_stable_edges <= edges_since_stopped_change == 3'h7 ?
          edges_since_stopped_change : edges_since_stopped_change + 3'd1;
    end
  end

  // High after the first clk edge out of reset, when the previous value of a
  // signal is valid
  logic out_of_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) out_of_reset <= 1'b0;
    else out_of_reset <= 1'b1;
  end

  // High if the stop of this request has reached the writer. A start clears the
  // last stop, for the same reason that a stop clears the last start.
  logic [3:0] stopped_number;
  logic has_stopped, writer_stopped_req;
  assign writer_stopped_req = has_stopped && stopped_number == req_number;
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) begin
      stopped_number <= '0;
      has_stopped <= 1'b0;
    end else if (tx_stop) begin
      stopped_number <= req_number;
      has_stopped <= 1'b1;
    end else if (tx_start_accepted) begin
      has_stopped <= 1'b0;
    end
  end

  ////////////////
  // Assertions //
  ////////////////
  // A request starts the writer once. A request that RESET ended may still
  // start it before the stop reaches the writer.
  assert_pattern_writer_cross_one_start_per_req: assert property (
      @(posedge tx_clk)
      tx_start_accepted |->
          !writer_started_req && !writer_stopped_req && (req_pending ||
          req_ended_by_reset)
  );

  assert_pattern_writer_cross_start_uses_accepted_mode: assert property (
      @(posedge tx_clk)
      tx_start |-> tx_type == accepted_type && tx_mode == accepted_mode
  );

  assert_pattern_writer_cross_start_within_latency: assert property (
      @(posedge tx_clk)
      req_pending && !writer_started_req &&
          edges_awaiting_start >= SYNC_LATENCY_EDGES |-> tx_start
  );

  assert_pattern_writer_cross_complete_for_pending_req: assert property (
      @(posedge clk)
      complete |-> req_pending && writer_completed_req
  );

  assert_pattern_writer_cross_complete_within_latency: assert property (
      @(posedge clk)
      req_pending && writer_completed_req |->
          edges_awaiting_complete <= SYNC_LATENCY_EDGES
  );

  // No pattern from before RESET remains when the host accepts a request again,
  // neither one that the writer is sending nor one that it has not accepted yet
  assert_pattern_writer_cross_nothing_left_when_ready: assert property (
      @(posedge clk)
      req_ready |-> !writer_busy && !tx_start
  );

  // RESET lasts while the host is stopping. After that nothing remains of a
  // request that RESET ended, and the next requester finds the host ready. The
  // writer is stopped even if that request had completed, because everything
  // that still waits for a stopped clock has to be discarded too.
  assert_pattern_writer_cross_idle_once_stop_done: assert property (
      @(posedge clk)
      req_ended_by_reset && !stopping |->
          !writer_busy && !tx_start && req_ready &&
        !cross_stop && !cross_stopped && (!req_not_stopped || stop_released)
  );

  // The device answers a stop once and releases its answer only after the stop
  // ends. The host counts as stopping during all of this. logical_phy contains
  // no device and assumes these rules.
  assert_pattern_writer_cross_stopped_rises_in_stop: assert property (
      @(posedge clk)
      out_of_reset && $rose(cross_stopped) |-> cross_stop
  );

  assert_pattern_writer_cross_stopped_falls_after_stop: assert property (
      @(posedge clk)
      out_of_reset && $fell(cross_stopped) |-> !cross_stop
  );

  assert_pattern_writer_cross_stopping_while_stopped: assert property (
      @(posedge clk)
      cross_stopped |-> stopping
  );

  assert_pattern_writer_cross_reset_requests_stop: assert property (
      @(posedge clk)
      ltsm_in_reset && req_not_stopped && !stop_released && !cross_stop |=>
          cross_stop
  );

  // Stop comes only from RESET, so no other run is ended early
  assert_pattern_writer_cross_stop_only_after_reset: assert property (
      @(posedge clk)
      cross_stop |-> req_ended_by_reset
  );

  assert_pattern_writer_cross_stop_answered_in_latency: assert property (
      @(posedge tx_clk)
      cross_stop != cross_stopped |->
          tx_edges_since_stop_change <= SYNC_LATENCY_EDGES
  );

  assert_pattern_writer_cross_writer_idle_when_stopped: assert property (
      @(posedge tx_clk)
      cross_stopped |-> !writer_busy
  );

  assert_pattern_writer_cross_stop_released_in_latency: assert property (
      @(posedge clk)
      cross_stop && cross_stopped |->
          edges_since_stopped_change <= SYNC_LATENCY_EDGES
  );

  assert_pattern_writer_cross_ready_after_stop: assert property (@(posedge clk)
    !cross_stop && !cross_stopped && !req_pending &&
        edges_since_stopped_change >= SYNC_LATENCY_EDGES |-> req_ready);

  // Host side of the toggles, all of which mainband_tx_domain_training assumes.
  // The host arms again only once the completion of the last arm has returned
  // and is acknowledged, or once its stop has completed. It acknowledges each
  // completion once. The type changes only with an arm. The stop rises only if
  // no stop is pending, and falls only after its answer. All three are low
  // after reset.
  logic arm_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) arm_pending <= 1'b0;
    else if (out_of_reset && $changed(cross_arm)) arm_pending <= 1'b1;
    else if (cross_ack != cross_complete || cross_stopped) arm_pending <= 1'b0;
  end

  assert_pattern_writer_cross_toggles_low_after_reset: assert property (
      @(posedge clk)
      !out_of_reset |-> !cross_arm && !cross_ack && !cross_stop
  );

  assert_pattern_writer_cross_arm_only_when_idle: assert property (
      @(posedge clk)
      out_of_reset && $changed(cross_arm) |-> !arm_pending &&
        $past(cross_complete == cross_ack && !cross_stop && !cross_stopped)
  );

  assert_pattern_writer_cross_stop_rises_after_stopped_low: assert property (
      @(posedge clk)
      out_of_reset && $rose(cross_stop) |-> $past(!cross_stopped)
  );

  assert_pattern_writer_cross_stop_falls_after_stopped: assert property (
      @(posedge clk)
      out_of_reset && $fell(cross_stop) |-> $past(cross_stopped)
  );

  assert_pattern_writer_cross_ack_only_for_new_complete: assert property (
      @(posedge clk)
      out_of_reset && $changed(cross_ack) |-> $past(cross_ack != cross_complete)
  );

  assert_pattern_writer_cross_mode_stable_between_arms: assert property (
      @(posedge clk)
      out_of_reset && !$changed(cross_arm) |-> $stable({cross_type, cross_mode})
  );

  assert_pattern_writer_cross_mode_matches_accepted_req: assert property (
      @(posedge clk)
      req_pending |-> cross_type == accepted_type && cross_mode == accepted_mode
  );

  // Host is busy while the writer is busy, and completes only a pending
  // request. Every requester assumes the same properties.
  pattern_writer_host_props #(.HOST_IS_DUT(1'b1)) u_host (
    .clk, .rst, .ltsm_in_reset, .req_valid, .req_ready, .complete);

  // `sending` covers all words that are still in flight in the PHY. A driver
  // may be turned off only once it is low. So it stays high from the start of a
  // request until the PHY has finished the last word of the burst or of its
  // postamble. The PHY may hold a word for `words_in_phy` edges.
  localparam int EDGE_COUNT_WIDTH = $bits(words_in_phy);

  // Software sets the count before training and does not change it. A count of
  // 0 applies as one edge. Both clocks are in one event, because otherwise each
  // clock could sample its own value.
  assume_pattern_writer_cross_words_in_phy_stable: assume property (
      @(posedge clk or posedge tx_clk) $stable(words_in_phy)
  );
  wire [EDGE_COUNT_WIDTH-1:0] phy_hold_edges = words_in_phy == '0 ?
      EDGE_COUNT_WIDTH'(1) : words_in_phy;

  // Last word of a run is output no later than its completion, and its
  // postamble follows without a gap, as mainband_tx_domain_training proves
  // (`assert_mainband_tx_training_word_out_only_in_burst`). Words that start
  // after the postamble come from Active and do not belong to the run.
  logic word_out_q, postamble_pending;
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) begin
      {word_out_q, postamble_pending} <= '0;
    end else begin
      word_out_q <= tx_word_out;
      postamble_pending <= !tx_start_accepted && !tx_stop &&
        (tx_complete || postamble_pending && !(tx_word_out && !word_out_q));
    end
  end

  // Edges since the PHY last accepted a word
  logic [EDGE_COUNT_WIDTH-1:0] edges_since_word_out;
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) edges_since_word_out <= '1;
    else if (tx_word_out) edges_since_word_out <= '0;
    else if (edges_since_word_out < phy_hold_edges) begin
      edges_since_word_out <= edges_since_word_out + 1'b1;
    end
  end

  assert_pattern_writer_cross_sending_while_pending: assert property (
      @(posedge clk)
      req_pending |-> sending
  );

  assert_pattern_writer_cross_sending_through_postamble: assert property (
      @(posedge clk)
      postamble_pending && writer_completed_req && !req_ended_by_reset &&
          edges_since_word_out < phy_hold_edges |->
        sending
  );

  // `sending` falls within the synchronizer latency after the PHY has finished
  logic [2:0] edges_after_host_done;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) edges_after_host_done <= '0;
    else if (req_pending || cross_sending) edges_after_host_done <= '0;
    else if (edges_after_host_done != 3'h7) begin
      edges_after_host_done <= edges_after_host_done + 3'd1;
    end
  end

  assert_pattern_writer_cross_sending_ends_after_phy: assert property (
      @(posedge clk)
      edges_after_host_done > SYNC_LATENCY_EDGES && req_ready |-> !sending
  );

  assert_pattern_writer_cross_sending_low_once_phy_done: assert property (
      @(posedge tx_clk)
      edges_since_word_out >= phy_hold_edges && !tx_word_out |=> !cross_sending
  );

  cover_pattern_writer_cross_sending_ends_after_tail: cover property (
      @(posedge clk)
      complete && postamble_pending ##1 sending [*5] ##1 !sending
  );

  // Smallest and the largest count that software can set
  cover_pattern_writer_cross_fewest_words_in_phy: cover property (@(posedge clk)
    words_in_phy == '0 && complete && postamble_pending ##[1:$] !sending);

  cover_pattern_writer_cross_most_words_in_phy: cover property (@(posedge clk)
    words_in_phy == '1 && complete && postamble_pending ##1 sending [*10]);

  ////////////
  // Covers //
  ////////////
  cover_pattern_writer_cross_back_to_back_reqs: cover property (
      @(posedge clk) complete ##1 req_accepted
  );

  // LFSR pattern completes through the crossing
  cover_pattern_writer_cross_lfsr_complete: cover property (@(posedge clk)
    complete && accepted_type == 2'd3);

  // RESET ends a pattern that the writer is sending, and the next one completes
  logic reset_cut_run;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) reset_cut_run <= 1'b0;
    else if (ltsm_in_reset && req_pending && writer_busy) reset_cut_run <= 1'b1;
  end

  cover_pattern_writer_cross_complete_after_reset_cut: cover property (
      @(posedge clk) reset_cut_run && complete
  );

  // RESET ends a pattern that the writer has not started yet
  cover_pattern_writer_cross_reset_before_writer_start: cover property (
      @(posedge tx_clk)
      tx_stop && req_ended_by_reset && !writer_started_req
  );

  // RESET stops the writer after a completed request
  cover_pattern_writer_cross_stop_after_complete: cover property (@(posedge clk)
    complete ##[1:$] $rose(cross_stop) && writer_completed_req);

  // Writer completes in the cycle in which the stop reaches it, so the
  // completion does not count
  cover_pattern_writer_cross_complete_during_stop: cover property (
      @(posedge tx_clk)
      tx_stop && tx_complete
  );

endmodule

bind PatternWriterCrossView pattern_writer_cross_fv u_fv (.*);
