// Checks the pattern reader crossing. The reader is replaced by what
// pattern_reader proves about it, so only the crossing is checked here.

// Number of consecutive clk edges, up to 7, that sampled signal_in at its
// current value, and the last two samples. The first flop of a Sync3 holds one
// of these two samples.
module pattern_reader_cross_age #(
  parameter int WIDTH = 1,
  parameter bit INIT = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic [WIDTH-1:0] signal_in,
  output logic [2:0] sampled_edges,
  output logic [WIDTH-1:0] first_sample,
  output logic [WIDTH-1:0] second_sample
);
  logic [2:0] unchanged_edges;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      unchanged_edges <= 3'd7;
      first_sample <= {WIDTH{INIT}};
      second_sample <= {WIDTH{INIT}};
    end else begin
      first_sample <= signal_in;
      second_sample <= first_sample;
      unchanged_edges <= signal_in != first_sample ?
          3'd1 : unchanged_edges == 3'd7 ?
          unchanged_edges : unchanged_edges + 3'd1;
    end
  end
  assign sampled_edges = signal_in == first_sample ? unchanged_edges : 3'd0;
endmodule

module pattern_reader_cross_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic ltsm_in_reset,
  input logic req_valid,
  input logic req_valid_in,
  input logic req_ready,
  input logic [1:0] req_type,
  input logic req_aggregate,
  input logic [15:0] req_threshold,
  input logic req_consecutive,
  input logic req_burst,
  input logic [15:0] req_ui,
  input logic [1:0] req_type_in,
  input logic req_aggregate_in,
  input logic [15:0] req_threshold_in,
  input logic req_consecutive_in,
  input logic req_burst_in,
  input logic [15:0] req_ui_in,
  input logic [15:0] req_iterations_in,
  input logic [2:0] req_idle_ui_in,
  input logic [15:0] req_iterations,
  input logic [2:0] req_idle_ui,
  input logic [3:0] words_in_phy_in,
  input logic [3:0] words_in_phy,
  input logic done,
  input logic resp_valid,
  input logic resp_ready,
  input logic [N_LANES-1:0] resp_lanes,
  input logic resp_aggregate,
  input logic resp_valid_lane,
  input logic verdict_final,
  input logic [2:0] remote_func_lanes,
  input logic [2:0] remote_func_lanes_in,
  input logic rx_start,
  input logic [1:0] rx_type,
  input logic rx_aggregate_mode,
  input logic [15:0] rx_threshold,
  input logic rx_consecutive,
  input logic rx_burst,
  input logic [15:0] rx_ui,
  input logic [15:0] rx_iterations,
  input logic [2:0] rx_idle_ui,
  input logic [3:0] rx_words,
  input logic rx_done,
  input logic [2:0] rx_func_lanes,
  input logic rx_req_ready,
  input logic rx_resp_valid,
  input logic rx_req_ready_in,
  input logic rx_resp_valid_in,
  input logic rx_resp_ready,
  input logic [N_LANES-1:0] rx_lanes,
  input logic rx_aggregate,
  input logic rx_valid_lane,
  input logic rx_final,
  input logic [N_LANES-1:0] rx_lanes_in,
  input logic rx_aggregate_in,
  input logic rx_valid_lane_in,
  input logic rx_word,
  input logic verdict_glitch,
  input logic rx_run,
  input logic clock_moves
);

  default disable iff (rst);

  //////////////////
  // Control side //
  //////////////////
  // A request is raised, waits for ready, and is answered by it. Only then does
  // the requester send its resp, for which the remote pattern waits. A request
  // may be dropped while it waits, which ends its window.
  logic req_accepted, req_raised, req_dropped, awaiting_ready, req_answered;
  assign req_accepted = req_valid && req_ready;

  // Flops of the view represent the flops of the requester and of the
  // reader. The design and the checker both start from them, so a fault in one
  // would affect both sides alike. They must therefore pass on the values of
  // their pins.
  logic rx_out_of_reset;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) rx_out_of_reset <= 1'b0;
    else rx_out_of_reset <= 1'b1;
  end

  assert_pattern_reader_cross_view_passes_request: assert property (
      @(posedge clk) 1'b1 |=>
      {req_type, req_aggregate, req_threshold, req_consecutive, req_burst,
       req_ui, req_iterations, req_idle_ui, words_in_phy} ==
      $past({req_type_in, req_aggregate_in, req_threshold_in,
             req_consecutive_in, req_burst_in, req_ui_in, req_iterations_in,
             req_idle_ui_in, words_in_phy_in})
  );

  assert_pattern_reader_cross_view_passes_reader_handshake: assert property (
      @(posedge rx_clk)
      rx_out_of_reset |-> {rx_req_ready, rx_resp_valid} ==
                 $past({rx_req_ready_in, rx_resp_valid_in})
  );

  // Windows are numbered from the raise of the request, when the host arms the
  // reader, so that a reader start and verdict can be matched to their host
  // window. host_window_open is high during that whole window, and req_answered
  // during the part after the answer.
  logic [2:0] request_number;
  logic window_armed, window_done, host_window_open;
  logic [59:0] request_bits;

  // Host holds a request back until it is certain whether a clock with a
  // switched source runs, and while the device may still read raw on a clock
  // that is not parked. `assert_pattern_reader_cross_request_hold_ends` bounds
  // the hold, and `assert_pattern_reader_cross_request_held_for_cause` excludes
  // any other reason.
  logic new_req_waiting;
  assign new_req_waiting = req_valid && !host_window_open;
  assign req_raised = new_req_waiting && !clock_moves && !host.clockUnsure &&
      host.mayMove;
  assign req_dropped = awaiting_ready && !req_valid;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      request_number <= '0;
      window_armed <= 1'b0;
      window_done <= 1'b0;
      host_window_open <= 1'b0;
      awaiting_ready <= 1'b0;
      req_answered <= 1'b0;
      request_bits <= '0;
    end else begin
      if (req_answered && done || host_window_open && (ltsm_in_reset ||
          req_dropped)) begin
        window_done <= 1'b1;
      end
      if (resp_valid && resp_ready || ltsm_in_reset) window_armed <= 1'b0;

      // Window ends if done falls after it was raised. A read of the
      // result, an LTSM reset and a request dropped before its answer also end
      // it.
      if (resp_valid && resp_ready || ltsm_in_reset || req_dropped ||
          window_done && !done) begin
        host_window_open <= 1'b0;
        req_answered <= 1'b0;
        awaiting_ready <= 1'b0;
      end else if (req_accepted) begin
        req_answered <= 1'b1;
        awaiting_ready <= 1'b0;
      end
      if (req_raised) begin
        request_number <= request_number + 3'd1;
        window_armed <= 1'b1;
        window_done <= 1'b0;
        host_window_open <= 1'b1;
        awaiting_ready <= 1'b1;
        request_bits <= {req_type, req_aggregate, req_threshold,
            req_consecutive,
                   req_burst, req_ui, req_iterations, req_idle_ui,
                   words_in_phy};
      end
    end
  end

  // Window for which each value of the arming toggle was last used. The
  // arming reaches the device late through its synchronizer, so a start is
  // matched to a window by the toggle value that it serves, not by its time. A
  // flip that the device never served applies to the next window. So the value
  // is assigned to a window when the arming is sent, even if the toggle does
  // not change.
  //
  // cycles_since_restart must reach REMOTE_LEAD_CYCLES, which is 128 with words
  // of more than 8 UI.
  localparam int SINCE_RESTART_WIDTH = SER_RATIO > 8 ? 8 : 7;
  logic [7:0] cycles_since_raise;
  logic [SINCE_RESTART_WIDTH-1:0] cycles_since_restart;
  logic arming_sent;
  logic [2:0] window_of_arming[2];
  assign arming_sent = cycles_since_raise == 8'd2;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      window_of_arming[0] <= '0;
      window_of_arming[1] <= '0;
    end else if (arming_sent) begin
      window_of_arming[device.io_cross_armToggle] <= request_number;
    end
  end
  logic [2:0] served_window;
  assign served_window = arming_sent &&
      device.armIn == device.io_cross_armToggle ?
    request_number : window_of_arming[device.armIn];

  //////////////////
  // Reader model //
  //////////////////
  // The reader's outputs are flops, so the _in ports are their next values. A
  // word on the start edge is the first word of the window (pattern_reader).
  logic reader_window, reader_result_pending, reader_window_next,
      reader_result_pending_next;
  assign reader_window_next = rx_start || reader_window && !rx_done;
  assign reader_result_pending_next = !rx_start && (reader_window && rx_done ||
      reader_result_pending && !rx_resp_ready);

  // reader_window_number is the window that the reader last started.
  // lanes_moved and done_came_early mark a Lane map change or a done ahead of
  // the host. reader_saw_word marks a compared word. reader_lanes_q is the Lane
  // map that the reader sampled on its last edge.
  logic [2:0] reader_window_number, reader_lanes_q;
  logic reader_started, reader_saw_word, lanes_moved, done_came_early,
      reader_lap_q, window_lap;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      reader_window <= 1'b0;
      reader_result_pending <= 1'b0;
      reader_window_number <= '0;
      reader_lanes_q <= '0;
      reader_lap_q <= 1'b0;
      reader_started <= 1'b0;
      reader_saw_word <= 1'b0;
      lanes_moved <= 1'b0;
      done_came_early <= 1'b0;
    end else begin
      reader_window <= reader_window_next;
      reader_result_pending <= reader_result_pending_next;
      reader_lanes_q <= rx_func_lanes;
      if (rx_start) begin
        reader_window_number <= served_window;
        reader_lap_q <= window_lap;
        reader_started <= 1'b1;
        reader_saw_word <= rx_word;
        lanes_moved <= 1'b0;
        done_came_early <= 1'b0;
      end else begin
        if (reader_window && rx_word) reader_saw_word <= 1'b1;
        if (reader_window && rx_func_lanes != reader_lanes_q) begin
          lanes_moved <= 1'b1;
        end
        if (reader_window && rx_done &&
            !(reader_window_number == request_number && window_done)) begin
          done_came_early <= 1'b1;
        end
      end
    end
  end

  // Bits from bit 0 on are every Lane, the aggregate and the Valid Lane
  localparam int VERDICT_WIDTH = N_LANES + 2;
  logic [VERDICT_WIDTH-1:0] rx_verdict, rx_verdict_in;
  assign rx_verdict = {rx_valid_lane, rx_aggregate, rx_lanes};
  assign rx_verdict_in = {rx_valid_lane_in, rx_aggregate_in, rx_lanes_in};

  // Handshake of the reader, as pattern_reader proves it. It is stated on the
  // reader's outputs, which the flops of the view reset to the values of an
  // idle reader.
  pattern_reader_engine_props #(.ENGINE_IS_DUT(1'b0)) u_reader (
    .clk(rx_clk), .rst, .start(rx_start), .done(rx_done),
    .resp_ready(rx_resp_ready), .req_ready(rx_req_ready),
    .resp_valid(rx_resp_valid), .verdict_final(rx_final));

  // In a window only a start, a word or a Lane map change can change the
  // verdict. Each word counts on its own edge
  // (`assert_pattern_reader_results_held_without_word`), as the 16 UI postamble
  // of the spec provides no edge after the last word.
  assume_pattern_reader_cross_verdict_moves_only_on_word: assume property (
      @(posedge rx_clk)
      !rx_start && !(reader_window && (rx_word ||
          rx_func_lanes != reader_lanes_q)) |->
        rx_verdict_in == rx_verdict
  );

  /////////////////
  // Environment //
  /////////////////
  // Largest number of clk edges between two edges of a running rx_clk, also
  // after a restart. It bounds how slowly rx_clk runs.
  //
  // With a Sync3 that is one cycle late in each direction, the alive round trip
  // takes five rx_clk edges and four clk edges, which must fit into the park
  // timeout of 3 x SER_RATIO. At 4 GT/s, the slowest rate, an rxDivClk period
  // is SER_RATIO / 5 control clocks, which is 6.4 with SER_RATIO 32. So a
  // running clock has an edge at least every 7 control clocks. With SER_RATIO 8
  // the limit is three, as the timeout allows.
  localparam int MAX_TICK_GAP_CYCLES = (SER_RATIO + 4) / 5 > 3 ?
      (SER_RATIO + 4) / 5 : 3;

  // Delays of the alive loop in clk edges, for the proof helpers. The device
  // outputs a flip at most five rx_clk edges after the echo changed, and the
  // flip crosses the host's Sync3 in four more clk edges. After a restart the
  // first echo change arrives within FIRST_ECHO_CYCLES and the second within
  // SECOND_ECHO_CYCLES. Both are less than the host's wait of 3 x SER_RATIO. A
  // clock that is parked for LONG_PARK_CYCLES reads as parked.
  localparam int LOOP_OUT_CYCLES = 5 * MAX_TICK_GAP_CYCLES;
  localparam int FIRST_ECHO_CYCLES = LOOP_OUT_CYCLES + 4;
  localparam int ECHO_CROSSED_CYCLES = FIRST_ECHO_CYCLES + 5;
  localparam int SECOND_ECHO_CYCLES =
      ECHO_CROSSED_CYCLES + FIRST_ECHO_CYCLES + 5;
  localparam int LONG_PARK_CYCLES = 3 * SER_RATIO + 16;

  // Running clock serves an arming within six edges. Five are for a Sync3
  // that samples it late and the flop after it, and one starts the reader. The
  // arming flips two cycles after the request, and `served` takes four cycles
  // to cross.
  localparam int ARMING_SERVED_CYCLES = 6 * MAX_TICK_GAP_CYCLES + 7;

  // rx_edge_mark changes on every rx_clk edge and never becomes equal to
  // rx_edge_mark_q, so any number of edges in one control clock is detected as
  // a tick
  logic [1:0] rx_edge_mark, rx_edge_mark_q;
  logic [3:0] cycles_since_tick;
  logic rx_run_q, rx_restarted, rx_ticked, pace_unknown;
  logic [4:0] ticks_since_restart;
  assign rx_restarted = rx_run && !rx_run_q;
  assign rx_ticked = rx_edge_mark != rx_edge_mark_q;

  // After a restart or a switch of the source the pace of the clock is unknown
  assign pace_unknown = rx_restarted || clock_moves;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      rx_edge_mark <= '0;
    end else begin
      rx_edge_mark <= rx_edge_mark - rx_edge_mark_q == 2'd3 ?
          rx_edge_mark - 2'd1 :
                                                    rx_edge_mark + 2'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rx_edge_mark_q <= '0;
      cycles_since_tick <= '0;
      rx_run_q <= 1'b0;
      ticks_since_restart <= '0;
    end else begin
      rx_edge_mark_q <= rx_edge_mark;

      // Parked clock has no pace. If clk edges were counted while it is
      // parked, a restart after MAX_TICK_GAP_CYCLES would break the rate
      // assumption at once, and no trace could contain one.
      cycles_since_tick <= rx_ticked || rx_restarted || !rx_run ? '0 :
             cycles_since_tick == 4'hF ?
                 cycles_since_tick : cycles_since_tick + 4'd1;
      rx_run_q <= rx_run;
      if (pace_unknown) ticks_since_restart <= 5'(rx_ticked && !clock_moves);
      else if (rx_ticked && ticks_since_restart != '1) begin
        ticks_since_restart <= ticks_since_restart + 5'd1;
      end
    end
  end

  // Largest number of rx_clk edges in one control clock. 64 GT/s requires a
  // control clock of 800 MHz or faster, so its period is at most 80 UI, or
  // 80.05 UI if the two clocks differ by 600 ppm. With words of more than 16 UI
  // a PHY may output the last word of a burst 16 UI after the previous one, so
  // one gap in the period can be shorter by that difference. The calculation
  // uses hundredths of a UI and rounds up.
  localparam int SHORT_GAP_UI = SER_RATIO > 16 ? SER_RATIO - 16 : 0;
  localparam int MAX_RX_EDGES_PER_CYCLE =
    (8005 + 100 * SHORT_GAP_UI + 100 * SER_RATIO - 1) / (100 * SER_RATIO);
  logic [5:0] rx_edge_count, rx_edge_count_q;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) rx_edge_count <= '0;
    else rx_edge_count <= rx_edge_count + 6'd1;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rx_edge_count_q <= '0;
    else rx_edge_count_q <= rx_edge_count;
  end

  assume_pattern_reader_cross_rx_edges_per_cycle_bounded: assume property (
      6'(rx_edge_count - rx_edge_count_q) <= 6'(MAX_RX_EDGES_PER_CYCLE)
  );

  // Verdict bits are logic in the reader. They ripple after an edge that
  // starts a window or compares a word, and after the edge that adds the last
  // word to the sum. Such an edge is called a stir.
  //
  // Host sample during the ripple can be neither the old value nor the new
  // one. The logic settles within one rx_clk period at its fastest rate, so
  // only the first sample after an edge is at risk. Any number of samples in a
  // row can be bad, as an edge can precede each of them.
  //
  // stir_mark changes on each stir and never becomes equal to stir_mark_q, so
  // any number of stirs in one control clock is detected.
  logic reader_window_q, verdict_stirred;
  logic [1:0] stir_mark, stir_mark_q;
  assign verdict_stirred = stir_mark != stir_mark_q;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      reader_window_q <= 1'b0;
      stir_mark <= '0;
    end else begin
      reader_window_q <= reader_window;
      if (rx_start || reader_window || reader_window_q) begin
        stir_mark <= stir_mark - stir_mark_q == 2'd3 ?
            stir_mark - 2'd1 : stir_mark + 2'd1;
      end
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) stir_mark_q <= '0;
    else stir_mark_q <= stir_mark;
  end

  assume_pattern_reader_cross_glitch_only_after_stir: assume property (
      @(posedge clk)
      verdict_glitch |-> verdict_stirred
  );

  // rx_clk is independent of the window. In the Tx initiated tests the results
  // req, which is the local done, may arrive before the first word or during
  // the run, and the run continues. Burst mode parks rx_clk in every idle gap,
  // and a burst can be a single edge. In free running clock mode rx_clk never
  // parks. A sweep may arm the next window while rx_clk still runs. Only the
  // covers below use the lengths of runs and windows.
  logic parked_in_window;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) parked_in_window <= 1'b0;
    else if (req_raised) parked_in_window <= !rx_run;
    else if (!rx_run) parked_in_window <= 1'b1;
  end

  // Remote clock follows from the steps of the remote. In Strobe mode it is
  // gated while Valid is low after the postamble, so it starts only with a
  // pattern, and a pattern waits for the local resp to the clear or init req.
  // That resp is sent only once the reader is ready, so no clock starts while a
  // request waits. In Continuous mode the clock starts once, in RXCLKCAL, where
  // no request waits.
  //
  // Clock may stop at any time, since a remote die may end a pattern late
  // or abandon training. The host may read a stopped clock as running for 3 x
  // SER_RATIO cycles and a round trip.
  //
  // One sideband message is 64 UI at 800 MHz, the rate of the control clock.
  localparam int MESSAGE_CYCLES = 64;

  // Clock that ran this long reads as running
  localparam int READS_RUNNING_CYCLES = SECOND_ECHO_CYCLES > MESSAGE_CYCLES ?
      SECOND_ECHO_CYCLES : MESSAGE_CYCLES;

  // At least three messages lie between the start of the remote clock and the
  // next local request. They are the results req, the local resp and the next
  // clear or init req. In Continuous mode there are more. The host needs only
  // two with SER_RATIO 32 and one with 8, so no more are assumed.
  //
  // Remote starts that clock, so no target can prove
  // `assume_pattern_reader_cross_req_long_after_restart`. The local part is
  // `assert_link_training_reader_windows_spaced` in link_training_sm, as such a
  // req lies between two local windows.
  localparam int REMOTE_LEAD_CYCLES = SER_RATIO > 8 ?
      2 * MESSAGE_CYCLES : MESSAGE_CYCLES;

  // Two requests answer two reqs of the remote die that are at least one
  // message apart, and the local resp to the first, if sent, lies between them.
  // A dropped request ended with a message, and the next request answers a
  // later one. So the spacing holds from the cycle in which the host accepted
  // the first. With SER_RATIO 8 half of it is enough.
  localparam int MIN_REQ_SPACING_CYCLES = SER_RATIO > 8 ?
      MESSAGE_CYCLES : MESSAGE_CYCLES / 2;
  logic rx_stops, restarted_since_raise, req_unanswered;
  logic [6:0] cycles_since_stop, cycles_since_reset;
  assign rx_stops = !rx_run && rx_run_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_raise <= '1;
      cycles_since_restart <= '1;
      cycles_since_stop <= '1;
      cycles_since_reset <= '0;
      restarted_since_raise <= 1'b0;
      req_unanswered <= 1'b0;
    end else begin
      if (cycles_since_reset != '1) begin
        cycles_since_reset <= cycles_since_reset + 7'd1;
      end
      if (req_raised) cycles_since_raise <= '0;
      else if (cycles_since_raise != '1) begin
        cycles_since_raise <= cycles_since_raise + 8'd1;
      end
      if (pace_unknown) cycles_since_restart <= '0;
      else if (cycles_since_restart != '1) begin
        cycles_since_restart <= cycles_since_restart + 1'b1;
      end
      if (rx_stops) cycles_since_stop <= '0;
      else if (cycles_since_stop != '1) begin
        cycles_since_stop <= cycles_since_stop + 7'd1;
      end

      // rx_clk has restarted since the request
      if (req_raised) restarted_since_raise <= 1'b0;
      else if (rx_restarted) restarted_since_raise <= 1'b1;
      if (req_raised) req_unanswered <= 1'b1;
      else if (req_accepted) req_unanswered <= 1'b0;
    end
  end

  // After a dropped request the remote die still waits for the local resp.
  // Training drops a request only when it leaves the test or fails. So the
  // clock starts next for a later pattern, which also waits for a request, or
  // in RXCLKCAL. At least three messages precede that start. They are the end
  // of the test and the done req and done resp of SPEEDIDLE. With SER_RATIO 8
  // one message is enough.
  localparam int DROPPED_REQ_CYCLES = SER_RATIO > 8 ?
      3 * MESSAGE_CYCLES : MESSAGE_CYCLES;

  // REPAIRCLK switches the source to a local clock that already runs, and later
  // back. The switch reaches the host one clock ahead of the PHY. The clock may
  // start on any edge from the PHY's request until shortly after the PHY
  // reports the switch. After it has run, its next start comes from the remote
  // again.
  //
  // No request waits when a switch starts, although the last window may still
  // be open. A request can arrive in the last cycle of the switch.
  // link_training_sm proves these rules
  // (`assert_link_training_no_pending_req_at_clock_move`,
  // `assert_link_training_no_reader_req_during_clock_move`).
  localparam int MOVE_LATE_CYCLES = SER_RATIO > 8 ? 8 : 3;
  logic [3:0] cycles_since_move;
  logic ran_since_move, clock_moving, start_is_from_switch;
  assign clock_moving = cycles_since_move < 4'(MOVE_LATE_CYCLES) &&
      !ran_since_move;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_move <= '1;
      ran_since_move <= 1'b1;
      start_is_from_switch <= 1'b0;
    end else begin
      cycles_since_move <= clock_moves ? '0 :
                    cycles_since_move == '1 ?
                        cycles_since_move : cycles_since_move + 4'd1;
      ran_since_move <= !clock_moves && (ran_since_move || rx_run);

      // High if the last start may come from a switch
      start_is_from_switch <= clock_moves ||
          start_is_from_switch && !(rx_restarted && !clock_moving);
    end
  end

  assume_pattern_reader_cross_no_request_at_switch: assume property (
      clock_moves |-> !awaiting_ready && !$past(req_valid && !req_ready)
  );

  assume_pattern_reader_cross_switch_lasts_one_cycle: assume property (
      clock_moves && req_valid |=>
      !clock_moves
  );

  // High if the source was switched after the last request
  logic switched_since_raise;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      switched_since_raise <= 1'b0;
    end else begin
      switched_since_raise <= clock_moves ||
          switched_since_raise && !req_raised;
    end
  end
  logic remote_awaits_resp;
  assign remote_awaits_resp = req_valid && !req_answered ||
                        req_unanswered &&
                            cycles_since_raise < 8'(DROPPED_REQ_CYCLES);

  // These rules use only clk flops, which are stable for the whole period, so
  // they hold on every step. If they were checked only at the next clk edge, a
  // trace could end in a state that they exclude.
  assume_pattern_reader_cross_no_restart_while_resp_awaited: assume property (
      remote_awaits_resp && !clock_moving |-> !rx_restarted
  );

  // After a local switch the remote die starts its clock only for a new
  // pattern. That pattern waits for a local request, or starts at least
  // DROPPED_REQ_CYCLES later.
  assume_pattern_reader_cross_no_restart_after_switch: assume property (
      switched_since_raise && !clock_moving &&
          cycles_since_restart < 8'(DROPPED_REQ_CYCLES) |-> !rx_restarted
  );

  assume_pattern_reader_cross_req_long_after_restart: assume property (
      new_req_waiting && !start_is_from_switch |->
          !rx_restarted && cycles_since_restart >= REMOTE_LEAD_CYCLES
  );

  // SBINIT and its messages precede any request
  assume_pattern_reader_cross_req_long_after_reset: assume property (
      new_req_waiting |-> cycles_since_reset >= MESSAGE_CYCLES
  );

  // Same on rx_clk, so that the first edge of a burst cannot occur before
  // the next clk edge checks it
  assume_pattern_reader_cross_running_edge_while_resp_awaited: assume property (
      @(posedge rx_clk)
      remote_awaits_resp && !clock_moving |-> rx_run_q
  );

  // Parked rx_clk has no edges
  assume_pattern_reader_cross_no_edge_while_parked: assume property (
      @(posedge rx_clk) rx_run
  );

  // Running rx_clk has an edge at least every MAX_TICK_GAP_CYCLES clk edges
  assume_pattern_reader_cross_running_clk_rate: assume property (
      @(posedge clk) rx_run |-> cycles_since_tick < MAX_TICK_GAP_CYCLES
  );

  logic [7:0] cycles_since_accept;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_accept <= '1;
    else if (req_accepted) cycles_since_accept <= '0;
    else if (cycles_since_accept != '1) begin
      cycles_since_accept <= cycles_since_accept + 8'd1;
    end
  end

  assume_pattern_reader_cross_requests_spaced: assume property (@(posedge clk)
    new_req_waiting |->
        cycles_since_raise >= MIN_REQ_SPACING_CYCLES &&
        cycles_since_accept >= 2 * MIN_REQ_SPACING_CYCLES);

  // Request holds its settings while it waits, and the LTSM holds the Lane
  // map from the raise to the end of the window. Both are checked on the edge
  // at which they would change, since a check one edge later would let a trace
  // end with the change.
  assume_pattern_reader_cross_req_fields_held: assume property (@(posedge clk)
    req_valid && !req_answered && !req_ready && req_valid_in |->
      {req_type_in, req_aggregate_in, req_threshold_in, req_consecutive_in,
       req_burst_in, req_ui_in, req_iterations_in, req_idle_ui_in} ==
      {req_type, req_aggregate, req_threshold, req_consecutive, req_burst,
       req_ui, req_iterations, req_idle_ui});

  // done represents the remote's results req or the end of its pattern, and the
  // pattern waits for the local resp. So a requester raises done only in its
  // window, and never while its request waits or when it drops one.
  assume_pattern_reader_cross_done_only_in_window: assume property (
      @(posedge clk)
      done |-> u_host.window_open
  );
  logic host_window_open_next;
  assign host_window_open_next =
    req_raised || host_window_open && !(resp_valid && resp_ready ||
        ltsm_in_reset || req_dropped);

  assume_pattern_reader_cross_lane_map_held_in_window: assume property (
      @(posedge clk)
      host_window_open_next |-> remote_func_lanes_in == remote_func_lanes
  );

  // Control clock never stops. rx_clk may stop, which the park timeout
  // covers.
  assume_pattern_reader_cross_clk_keeps_rising: assume property (
      s_eventually clk
  );

  assume_pattern_reader_cross_clk_keeps_falling: assume property (
      s_eventually !clk
  );

  ////////////////
  // Assertions //
  ////////////////
  // request_number wraps after eight windows that the reader never started,
  // which would make an old start look current, so the lap is flagged until the
  // next start
  logic reader_window_lapped;
  assign reader_window_lapped = window_lap != reader_lap_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) window_lap <= 1'b0;
    else if (req_raised && request_number + 3'd1 == reader_window_number &&
        !reader_window_lapped) begin
      window_lap <= !window_lap;
    end
  end

  logic is_current_window;
  assign is_current_window = reader_started &&
      reader_window_number == request_number && !reader_window_lapped;

  // Reader starts with the request that the host accepted, and with the
  // word count that software had set at that time
  assert_pattern_reader_cross_reader_starts_with_request: assert property (
      @(posedge rx_clk)
      rx_start |-> {rx_type, rx_aggregate_mode, rx_threshold, rx_consecutive,
                    rx_burst, rx_ui, rx_iterations, rx_idle_ui, rx_words} ==
                   request_bits
  );

  // Cycle in which a verdict becomes final
  logic verdict_final_q, verdict_rose;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) verdict_final_q <= 1'b0;
    else verdict_final_q <= verdict_final;
  end
  assign verdict_rose = verdict_final && resp_valid && !verdict_final_q;

  // Run that compared no word, for the covers
  logic failed_without_word;
  assign failed_without_word = !reader_saw_word && resp_lanes == '0 &&
      !resp_aggregate;

  // Results req ends the compare and requests the logged result, and a req
  // in the middle of a pattern arrives while the reader still compares. So the
  // result must be one whole verdict that the reader held at one time from done
  // on, and never a mix of two. If the reader had not started the window, the
  // result must be a fail. Bad samples may occur at any time, and none may
  // reach the result.
  localparam int HISTORY_DEPTH = 12;
  logic done_recorded, verdict_in_history;
  logic [VERDICT_WIDTH-1:0] current_verdict, resp_verdict;
  logic [VERDICT_WIDTH-1:0] verdict_history[1:HISTORY_DEPTH];
  logic done_history[1:HISTORY_DEPTH];
  assign done_recorded = window_armed && (req_answered && done || window_done);
  assign current_verdict = {VERDICT_WIDTH{is_current_window}} & rx_verdict;
  assign resp_verdict = {resp_valid_lane, resp_aggregate, resp_lanes};
  for (genvar i = 1; i <= HISTORY_DEPTH; i++) begin : g_history
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        verdict_history[i] <= '0;
        done_history[i] <= 1'b0;
      end else begin
        verdict_history[i] <= i == 1 ?
            current_verdict : verdict_history[i == 1 ? 1 : i - 1];
        done_history[i] <= (i == 1 ?
            done_recorded : done_history[i == 1 ? 1 : i - 1]) && !req_raised;
      end
    end
  end
  always_comb begin
    verdict_in_history = 1'b0;
    for (int i = 1; i <= HISTORY_DEPTH; i++) begin
      verdict_in_history |=
          done_history[i] && resp_verdict == verdict_history[i];
    end
  end

  assert_pattern_reader_cross_verdict_is_whole_sample: assert property (
      @(posedge clk) verdict_rose |-> verdict_in_history
  );

  cover_pattern_reader_cross_verdict_stays_final_across_ticks: cover property (
      @(posedge clk)
      verdict_final && host_window_open && rx_ticked
          ##[1:12] verdict_final && host_window_open
  );

  // When the verdict becomes final, the reader has stopped comparing or its
  // clock has stopped. A stopped clock may restart just as the result becomes
  // final. The result is then the one from the stop, as the words after it
  // arrived too late for the test.
  logic [3:0] cycles_without_tick, cycles_since_wake;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_without_tick <= '0;
    end else begin
      cycles_without_tick <= rx_ticked ? '0 : cycles_without_tick == '1 ?
          cycles_without_tick :
                        cycles_without_tick + 4'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_wake <= '1;
    end else begin
      cycles_since_wake <= rx_ticked &&
          cycles_without_tick >= 4'(MAX_TICK_GAP_CYCLES) ? '0 :
                       cycles_since_wake == '1 ? '1 : cycles_since_wake + 4'd1;
    end
  end

  assert_pattern_reader_cross_verdict_waits_for_reader_stop: assert property (
      @(posedge clk)
      verdict_rose && is_current_window && reader_window &&
          cycles_without_tick < 4'(MAX_TICK_GAP_CYCLES - 1) |->
          cycles_since_wake <= 4'd6
  );

  cover_pattern_reader_cross_verdict_as_clk_wakes: cover property (
      @(posedge clk)
      verdict_rose && is_current_window && reader_window &&
          cycles_without_tick < 4'(MAX_TICK_GAP_CYCLES - 1) &&
          cycles_since_wake <= 4'd6
  );

  cover_pattern_reader_cross_verdict_while_reader_running: cover property (
      @(posedge clk)
      verdict_rose && is_current_window && reader_window &&
          cycles_without_tick < 4'(MAX_TICK_GAP_CYCLES - 1)
  );

  // Run of the window had a stable Lane map and no done ahead of the local
  // one
  assert_pattern_reader_cross_verdict_from_clean_run: assert property (
      @(posedge clk)
      verdict_rose && is_current_window |-> !lanes_moved && !done_came_early
  );

  // Reader compared the Lanes that the requester selected, which a stable
  // map alone does not show
  assert_pattern_reader_cross_reader_uses_window_lane_map: assert property (
      is_current_window && host_window_open |->
      reader_lanes_q == remote_func_lanes
  );

  // Remote starts after the answer, and without a preamble its first word
  // may arrive on the first rx_clk edge after a restart. The reader compares
  // and steps its LFSR only in its window. So from the answer on every word
  // must fall in a run of this window, wherever the clock stopped before it.
  assert_pattern_reader_cross_word_falls_in_window: assert property (
      @(posedge rx_clk)
      rx_word && req_answered && !window_done |->
        rx_start ? served_window == request_number : reader_window &&
            reader_window_number == request_number && !reader_window_lapped
  );

  // Answer waits until a running clock has served the arming, or until the
  // host reads a stopped clock as parked. The clock may stop just before it
  // serves the arming, so both waits can follow each other. Nothing after that
  // restarts the wait.
  localparam int READY_LIMIT_CYCLES =
      ARMING_SERVED_CYCLES + 1 + LONG_PARK_CYCLES;

  assert_pattern_reader_cross_ready_in_time: assert property (@(posedge clk)
    awaiting_ready && req_valid && !req_ready |->
        cycles_since_raise < 8'(READY_LIMIT_CYCLES));

  // Host accepts a request at once, unless the source was switched or the
  // device still reads raw. After a switch the clock must have served the last
  // arming, or be read as parked. A running clock then clears the device's
  // chain in four edges, and the echo takes four cycles to cross. The clock may
  // stop once during this time.
  localparam int ECHO_LIMIT_CYCLES =
      SECOND_ECHO_CYCLES + 4 * MAX_TICK_GAP_CYCLES + 7;
  localparam int HOLD_LIMIT_CYCLES =
      ECHO_LIMIT_CYCLES + LONG_PARK_CYCLES + MOVE_LATE_CYCLES + 4;
  logic [8:0] cycles_held;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_held <= '0;
    end else begin
      cycles_held <= !new_req_waiting ||
          req_raised ? '0 : cycles_held == '1 ? cycles_held : cycles_held + 9'd1;
    end
  end

  assert_pattern_reader_cross_request_hold_ends: assert property (@(posedge clk)
    new_req_waiting && !req_raised |-> cycles_held < 9'(HOLD_LIMIT_CYCLES));

  // Wait of this length does occur, with 59 clocks for SER_RATIO 8 and 168
  // for 32. The bound is higher, as it adds the longest time of each part.
  localparam int LONG_HOLD_CYCLES =
      MOVE_LATE_CYCLES + 3 * SER_RATIO + 8 * MAX_TICK_GAP_CYCLES + 8;

  cover_pattern_reader_cross_request_held_long: cover property (@(posedge clk)
    req_raised && cycles_held >= 9'(LONG_HOLD_CYCLES));

  // Host's view of the clock, and the signal that selects the device's
  // multiplexers. The echo of the signal takes at most four control clock
  // edges.
  logic host_reads_parked, device_reads_raw;
  logic [3:0] raw_history;
  assign host_reads_parked = host.rxParked;
  assign device_reads_raw = device.io_cross_rawEcho;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) raw_history <= '1;
    else raw_history <= {raw_history[2:0], device_reads_raw};
  end

  assert_pattern_reader_cross_request_held_for_cause: assert property (
      @(posedge clk)
      new_req_waiting && !req_raised |->
          switched_since_raise || !host_reads_parked && (device_reads_raw ||
          raw_history != '0)
  );

  cover_pattern_reader_cross_held_then_raised_running: cover property (
      @(posedge clk)
      new_req_waiting && !req_raised ##1 req_raised && rx_run
  );

  cover_pattern_reader_cross_held_then_raised_parked: cover property (
      @(posedge clk)
      new_req_waiting && !req_raised ##1 req_raised && !rx_run
  );

  // First edge of the clock serves a window that was closed while the clock
  // was stopped, and the next request waits for that
  cover_pattern_reader_cross_held_for_unserved_window: cover property (
      @(posedge clk)
      host_window_open && !rx_run && !clock_moves
          ##1 !host_window_open && !rx_run [*1:$] ##1
      clock_moves [*1:$] ##1 new_req_waiting && host.lastUnserved && rx_run
          ##[1:$]
      req_raised && !host.lastUnserved
  );

  // Request that waits only for the echo. The clock runs, or it stopped
  // before it had cleared the device's chain. A parked clock needs no such
  // wait.
  cover_pattern_reader_cross_held_for_echo_running: cover property (
      @(posedge clk)
      new_req_waiting && !req_raised && !clock_moves && !host.clockUnsure &&
          rx_run ##1
      req_raised && rx_run
  );

  cover_pattern_reader_cross_held_for_echo_stopped: cover property (
      @(posedge clk)
      new_req_waiting && !req_raised && !clock_moves && !host.clockUnsure &&
          !switched_since_raise && !rx_run
      ##1 req_raised
  );

  cover_pattern_reader_cross_raised_with_echo_still_raw: cover property (
      @(posedge clk)
      req_raised && device_reads_raw && !host.readRaw
  );

  // For every request without an answer, cycles_held or cycles_since_raise
  // counts
  assert_pattern_reader_cross_inv_request_wait_states: assert property (
      @(posedge clk)
      (awaiting_ready -> host_window_open && !window_done && !req_answered) &&
          (req_answered -> host_window_open) &&
      u_host.window_open == req_answered &&
          (req_answered -> u_host.done_seen == window_done) &&
      (req_valid && !u_host.window_open && !ltsm_in_reset -> new_req_waiting ||
          awaiting_ready)
  );

  // Interface counts the same cycles. Its count is one less if the reset of
  // the LTSM ended just as the request arrived, and one more when a request is
  // dropped.
  assert_pattern_reader_cross_inv_host_wait_count: assert property (
      @(posedge clk)
      u_host.g_host.wait_cycles != '0 |->
        !req_valid &&
            u_host.g_host.wait_cycles <=
            9'(HOLD_LIMIT_CYCLES + READY_LIMIT_CYCLES + 2) ||
        new_req_waiting && u_host.g_host.wait_cycles <= cycles_held ||
        awaiting_ready && cycles_since_raise <= 8'(READY_LIMIT_CYCLES) &&
        u_host.g_host.wait_cycles <=
            9'(HOLD_LIMIT_CYCLES) + cycles_since_raise + 9'd1
  );

  // Request that was dropped leaves no window, no verdict and no answer
  assert_pattern_reader_cross_dropped_request_leaves_nothing: assert property (
      @(posedge clk)
      !host_window_open && !req_valid |-> !req_ready && !resp_valid
  );

  // After the host ends a window the reader's window must close, or the reader
  // continues to compare and to step the LFSR that it shares with the mainband.
  // The LTSM moves on only after one more sideband message, which takes 64
  // control clocks. The host needs four cycles to send done or a new request,
  // and eight rx_clk edges follow. This takes 60 control clocks at the slowest
  // rate of one edge every 7.
  //
  // Parked rx_clk closes the window on its first edges after the restart. A
  // window that the host has left also counts as ended.
  localparam int HOST_SEND_CYCLES = 4;
  localparam int WINDOW_CLOSE_EDGES = 8;
  logic window_ended;
  logic [2:0] cycles_since_host_end;
  logic [3:0] edges_open_after_end;
  assign window_ended = !is_current_window || window_done;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_host_end <= '0;
    else if (req_raised || host_window_open && !window_done &&
             (req_answered && done || ltsm_in_reset || req_dropped)) begin
      cycles_since_host_end <= '0;
    end else if (cycles_since_host_end != HOST_SEND_CYCLES) begin
      cycles_since_host_end <= cycles_since_host_end + 3'd1;
    end
  end

  // Cleared asynchronously, so that a parked rx_clk does not carry the count of
  // one window into the next
  logic host_still_sending;
  assign host_still_sending = rst || cycles_since_host_end != HOST_SEND_CYCLES;
  always_ff @(posedge rx_clk or posedge host_still_sending) begin
    if (host_still_sending) edges_open_after_end <= '0;
    else if (rx_start || !reader_window_next || !window_ended) begin
      edges_open_after_end <= '0;
    end else if (edges_open_after_end != '1) begin
      edges_open_after_end <= edges_open_after_end + 4'd1;
    end
  end

  assert_pattern_reader_cross_reader_window_closes: assert property (
      @(posedge rx_clk)
      edges_open_after_end < WINDOW_CLOSE_EDGES
  );

  // While raw is selected, the device reads the arming and the Lane map without
  // a synchronizer, from copies that the host holds for it. It reads the
  // request word this way at every start.
  //
  // Host flops change on clk edges. So the first rx_clk edge after such a clk
  // edge can sample during the change and must not use the raw value. Any later
  // edge comes a full period after the change. The clocks are free here, so
  // this period represents the setup time of a flop. An edge on the same step
  // samples the old value.
  logic host_reads_parked_q, device_reads_raw_q, arm_toggle_q, read_raw_q,
      raw_arm, raw_arm_q;
  logic [2:0] sent_lanes_q, raw_lanes, raw_lanes_q;
  assign raw_arm = device.io_cross_rawArm;
  assign raw_lanes = device.io_cross_rawFuncLanes;
  logic [59:0] req_word_q, req_word;
  assign req_word = {device.io_cross_reqBits_patternType,
                  device.io_cross_reqBits_comparisonMode,
                  device.io_cross_reqBits_errorThreshold,
                  device.io_cross_reqBits_doConsecutiveCount,
                  device.io_cross_reqBits_burstMode,
                  device.io_cross_reqBits_patternUi,
                  device.io_cross_reqBits_iterationCount,
                  device.io_cross_reqBits_idleUi,
                  device.io_cross_wordsInPhy};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      arm_toggle_q <= 1'b0;
      host_reads_parked_q <= 1'b0;
      device_reads_raw_q <= 1'b1;
      read_raw_q <= 1'b1;
      sent_lanes_q <= '0;
      raw_arm_q <= 1'b0;
      raw_lanes_q <= '0;
      req_word_q <= '0;
    end else begin
      arm_toggle_q <= device.io_cross_armToggle;
      host_reads_parked_q <= host_reads_parked;
      device_reads_raw_q <= device_reads_raw;
      read_raw_q <= device.io_cross_readRaw;
      sent_lanes_q <= device.io_cross_remoteFuncLanes;
      raw_arm_q <= raw_arm;
      raw_lanes_q <= raw_lanes;
      req_word_q <= req_word;
    end
  end
  logic raw_arm_just_moved, raw_lanes_just_moved, lanes_just_moved,
      req_just_moved, raw_just_moved;
  assign raw_arm_just_moved = raw_arm != raw_arm_q && !rx_ticked;
  assign raw_lanes_just_moved = raw_lanes != raw_lanes_q && !rx_ticked;
  assign lanes_just_moved = device.io_cross_remoteFuncLanes != sent_lanes_q &&
      !rx_ticked;
  assign req_just_moved = req_word != req_word_q && !rx_ticked;
  assign raw_just_moved = device_reads_raw != device_reads_raw_q && !rx_ticked;

  // State of the select does not matter, since a multiplexer of the
  // opposite structure can pass a changing input while that input is not
  // selected
  assert_pattern_reader_cross_raw_arming_not_sampled_moving: assert property (
      @(posedge rx_clk) !raw_arm_just_moved
  );

  // LTSM may change the Lane map at any time between windows. A reader that
  // still runs then only changes a verdict that is already final.
  assert_pattern_reader_cross_raw_lane_map_not_sampled_moving: assert property (
      @(posedge rx_clk)
      host_window_open && !verdict_final |-> !raw_lanes_just_moved
  );

  // Host changes values that may be read raw only while it reads the clock
  // as parked. The select falls on control clock edges and not with readRaw.
  assert_pattern_reader_cross_raw_copies_move_only_parked: assert property (
      @(posedge clk)
      device.io_cross_readRaw && !read_raw_q || raw_arm != raw_arm_q ||
        raw_lanes != raw_lanes_q |-> host_reads_parked_q
  );

  // Values that the device reads raw equal those that the host sends. The
  // Lane map matters only in an open window, as above.
  assert_pattern_reader_cross_raw_copies_match_host: assert property (
      @(posedge rx_clk)
      device_reads_raw |-> raw_arm == device.io_cross_armToggle &&
        (!host_window_open || verdict_final ||
         raw_lanes == device.io_cross_remoteFuncLanes)
  );

  // On a running clock an edge directly after a change of the Lane map must use
  // the value in the synchronizer. The CDC run treats the Lane map as stable
  // for the parked read, so it cannot detect a missing synchronizer.
  assert_pattern_reader_cross_lane_map_change_synchronized: assert property (
      @(posedge rx_clk)
      lanes_just_moved && host_window_open && !verdict_final |-> rx_func_lanes ==
        {device.io_engine_remoteFuncLanes_REG_8,
         device.io_engine_remoteFuncLanes_REG_5,
         device.io_engine_remoteFuncLanes_REG_2}
  );

  assert_pattern_reader_cross_raw_request_not_sampled_moving: assert property (
      @(posedge rx_clk)
      device.io_engine_req_valid |-> !req_just_moved
  );

  // Multiplexer can glitch while its select changes even if its inputs are
  // equal, and a start from such a glitch could also occur in ACTIVE. So on a
  // running clock only control clock edges may change the select. A select that
  // changes with a host flop does so while the clock is stopped.
  assert_pattern_reader_cross_raw_select_not_sampled_moving: assert property (
      @(posedge rx_clk) !raw_just_moved
  );

  assert_pattern_reader_cross_raw_select_rises_on_stopped_clk: assert property (
      @(posedge clk)
      device_reads_raw && !device_reads_raw_q |-> !rx_run && !rx_ticked
  );

  // When the select falls, every stage of the synchronizers must hold what the
  // host sends, or the reader would receive an older value afterwards. The rule
  // has no clock, as rx_clk may stop directly after that edge.
  logic arming_stages_current, lane_stages_current;
  assign arming_stages_current = {4{device.io_cross_armToggle}} ==
    {device.armIn_armLate, device.armIn_armLate_REG,
     device.armIn_armLate_REG_1, device.armIn_armLate_REG_2};
  assign lane_stages_current = {3{device.io_cross_remoteFuncLanes}} ==
    {device.io_engine_remoteFuncLanes_REG_8,
     device.io_engine_remoteFuncLanes_REG_5,
     device.io_engine_remoteFuncLanes_REG_2,
     device.io_engine_remoteFuncLanes_REG_7,
     device.io_engine_remoteFuncLanes_REG_4,
     device.io_engine_remoteFuncLanes_REG_1,
     device.io_engine_remoteFuncLanes_REG_6,
     device.io_engine_remoteFuncLanes_REG_3,
     device.io_engine_remoteFuncLanes_REG};

  assert_pattern_reader_cross_stages_current_as_select_falls: assert property (
      device_reads_raw_q && !device_reads_raw |->
          arming_stages_current && raw_arm == device.io_cross_armToggle &&
        (!host_window_open || verdict_final ||
         lane_stages_current && raw_lanes == device.io_cross_remoteFuncLanes)
  );

  // The host requests raw only while a request waits for its answer. After the
  // answer the remote's clock may run at any time.
  assert_pattern_reader_cross_raw_asked_only_while_waiting: assert property (
      @(posedge clk)
      device.io_cross_readRaw && !read_raw_q |->
          $past(awaiting_ready && !req_accepted)
  );

  // Each arming starts the reader once. Any other start would have no request
  // and could occur in ACTIVE.
  logic [1:0] arming_count, start_count;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) arming_count <= '0;
    else if (device.io_cross_armToggle != arm_toggle_q) begin
      arming_count <= arming_count + 2'd1;
    end
  end
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) start_count <= '0;
    else if (rx_start) start_count <= start_count + 2'd1;
  end

  // arming_count is one cycle late
  assert_pattern_reader_cross_reader_starts_once_per_arming: assert property (
      @(posedge rx_clk)
      rx_start |->
          2'(arming_count + 2'(device.io_cross_armToggle != arm_toggle_q)) ==
                   2'(start_count + 2'd1)
  );

  // Clock that restarted at least READS_RUNNING_CYCLES ago and has run since
  // reads as running. So the device never uses a raw host signal on a running
  // clock near a request. This is a helper for the raw assertions above.
  assert_pattern_reader_cross_inv_running_not_parked: assert property (
      @(posedge clk)
      rx_run && rx_run_q && cycles_since_restart >= READS_RUNNING_CYCLES |->
          !host_reads_parked
  );

  // Arming is sent two cycles after the request, through two host flops. It
  // flips at that time, unless it replaces an arming that was not served.
  assert_pattern_reader_cross_inv_arming_soon_time: assert property (
      @(posedge clk)
      host.armSoon |-> cycles_since_raise == 7'd0
  );

  assert_pattern_reader_cross_inv_arming_now_time: assert property (
      @(posedge clk)
      host.armNow |-> cycles_since_raise == 7'd1
  );

  assert_pattern_reader_cross_inv_arming_move_time: assert property (
      @(posedge clk)
      device.io_cross_armToggle != arm_toggle_q |-> cycles_since_raise == 7'd2
  );

  // Helpers for the verdict. Each clk edge samples the verdict and the count of
  // the stirs through the same Sync3s. The histories hold values at the last
  // clk edges. stir_history shows whether a stir occurred between two edges,
  // and current_window_history whether the reader was on the window.
  localparam int SAMPLE_CYCLE = 5;
  localparam int FINAL_CYCLE = SAMPLE_CYCLE + (MAX_TICK_GAP_CYCLES > 5 ?
      MAX_TICK_GAP_CYCLES : 5);
  localparam int STIR_HISTORY_DEPTH = FINAL_CYCLE + 5;
  logic [5:0] stir_count_history[1:STIR_HISTORY_DEPTH];
  logic stir_history[1:STIR_HISTORY_DEPTH],
      current_window_history [1:STIR_HISTORY_DEPTH];
  logic [VERDICT_WIDTH-1:0] verdict_stage0, verdict_stage1, verdict_stage2,
      host_held_verdict;
  logic [5:0] count_stage0, count_stage1, count_stage2;
  for (genvar i = 1; i <= STIR_HISTORY_DEPTH; i++) begin : g_stir_history
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        stir_count_history[i] <= '0;
        stir_history[i] <= 1'b0;
        current_window_history[i] <= 1'b0;
      end else begin
        stir_count_history[i] <= i == 1 ?
            device.stirCount : stir_count_history[i == 1 ? 1 : i - 1];
        stir_history[i] <= i == 1 ? verdict_stirred : stir_history[i == 1 ?
            1 : i - 1];
        current_window_history[i] <= i == 1 ?
            is_current_window : current_window_history[i == 1 ? 1 : i - 1];
      end
    end
  end
  function automatic logic [5:0] to_gray(logic [5:0] binary);
    return binary ^ (binary >> 1);
  endfunction

  // High if each bit of the sample comes from one of the two counts
  function automatic logic is_mix_of(
      logic [5:0] sample, first_count, second_count);
    return ((sample ^ to_gray(first_count)) &
        (sample ^ to_gray(second_count))) == '0;
  endfunction
  assign verdict_stage0 = {host.valid_REG, host.aggregate_REG,
      host.lanes_REG_45,
    host.lanes_REG_42, host.lanes_REG_39, host.lanes_REG_36, host.lanes_REG_33,
    host.lanes_REG_30, host.lanes_REG_27, host.lanes_REG_24, host.lanes_REG_21,
    host.lanes_REG_18, host.lanes_REG_15, host.lanes_REG_12, host.lanes_REG_9,
    host.lanes_REG_6, host.lanes_REG_3, host.lanes_REG};
  assign verdict_stage1 = {host.valid_REG_1, host.aggregate_REG_1,
      host.lanes_REG_46,
    host.lanes_REG_43, host.lanes_REG_40, host.lanes_REG_37, host.lanes_REG_34,
    host.lanes_REG_31, host.lanes_REG_28, host.lanes_REG_25, host.lanes_REG_22,
    host.lanes_REG_19, host.lanes_REG_16, host.lanes_REG_13, host.lanes_REG_10,
    host.lanes_REG_7, host.lanes_REG_4, host.lanes_REG_1};
  assign verdict_stage2 = {host.valid_REG_2, host.aggregate_REG_2,
      host.lanes_REG_47,
    host.lanes_REG_44, host.lanes_REG_41, host.lanes_REG_38, host.lanes_REG_35,
    host.lanes_REG_32, host.lanes_REG_29, host.lanes_REG_26, host.lanes_REG_23,
    host.lanes_REG_20, host.lanes_REG_17, host.lanes_REG_14, host.lanes_REG_11,
    host.lanes_REG_8, host.lanes_REG_5, host.lanes_REG_2};
  assign count_stage0 = {host.stirs_REG_15, host.stirs_REG_12, host.stirs_REG_9,
    host.stirs_REG_6, host.stirs_REG_3, host.stirs_REG};
  assign count_stage1 = {host.stirs_REG_16, host.stirs_REG_13,
      host.stirs_REG_10,
    host.stirs_REG_7, host.stirs_REG_4, host.stirs_REG_1};
  assign count_stage2 = {host.stirs_REG_17, host.stirs_REG_14,
      host.stirs_REG_11,
    host.stirs_REG_8, host.stirs_REG_5, host.stirs_REG_2};
  assign host_held_verdict = {host.heldValid, host.heldAggregate,
      host.heldLanes};

  // Device counts each stir, and its count grows by no more than the number
  // of rx_clk edges
  assert_pattern_reader_cross_inv_stir_gray_code: assert property (
      device.stirGray == to_gray(device.stirCount)
  );

  assert_pattern_reader_cross_inv_stir_flop: assert property (
      device.stir_REG == reader_window_q
  );

  assert_pattern_reader_cross_inv_stir_count_step: assert property (
      6'(device.stirCount - stir_count_history[1]) <=
          6'(rx_edge_count - rx_edge_count_q) &&
      (device.stirCount != stir_count_history[1]) == verdict_stirred
  );
  for (genvar i = 1; i < STIR_HISTORY_DEPTH; i++) begin : g_count_step
    assert_pattern_reader_cross_inv_stir_count_history: assert property (
        6'(stir_count_history[i] - stir_count_history[i+1]) <=
            6'(MAX_RX_EDGES_PER_CYCLE) &&
            (stir_count_history[i] != stir_count_history[i+1]) ==
            stir_history[i]
    );
  end

  // What each stage of the count's Sync3 can hold
  assert_pattern_reader_cross_inv_count_stage0_mix: assert property (
      is_mix_of(count_stage0, stir_count_history[1], stir_count_history[2])
  );

  assert_pattern_reader_cross_inv_count_stage1_mix: assert property (
      is_mix_of(count_stage1, stir_count_history[2], stir_count_history[3])
  );

  assert_pattern_reader_cross_inv_count_stage2_mix: assert property (
      is_mix_of(count_stage2, stir_count_history[3], stir_count_history[4])
  );

  // Count that has not changed is a mix of each pair of counts from which it
  // was sampled
  for (genvar m = 0; m <= FINAL_CYCLE; m++) begin : g_count_still
    assert_pattern_reader_cross_inv_still_count_is_mix: assert property (
        host.still >= 4'(m) |->
            is_mix_of(host.stirred_REG, stir_count_history[4+m],
            stir_count_history[5+m])
    );
  end

  // No stir occurred directly before the sample that the host used
  assert_pattern_reader_cross_inv_no_stir_before_sample: assert property (
      host.still == 4'(FINAL_CYCLE) && count_stage2 == host.stirred_REG |->
        !stir_history[FINAL_CYCLE-2]
  );

  // Without a stir the verdict equals that at the last clk edge
  assert_pattern_reader_cross_inv_verdict_same_without_stir: assert property (
      !verdict_stirred && cycles_since_raise != '0 |->
          current_verdict == verdict_history[1]
  );

  assert_pattern_reader_cross_inv_reader_verdict_same: assert property (
      !verdict_stirred && current_window_history[1] && is_current_window &&
          cycles_since_raise != '0 |-> rx_verdict == verdict_history[1]
  );
  for (genvar i = 1; i < HISTORY_DEPTH; i++) begin : g_verdict_same
    assert_pattern_reader_cross_inv_history_same_without_stir: assert property (
        !stir_history[i] && cycles_since_raise > 7'(i) |->
            verdict_history[i] == verdict_history[i+1]
    );
  end

  // Without a stir each stage holds the whole verdict
  assert_pattern_reader_cross_inv_verdict_stage0: assert property (
      !stir_history[1] && current_window_history[1] &&
          cycles_since_raise != '0 |-> verdict_stage0 == verdict_history[1]
  );

  assert_pattern_reader_cross_inv_verdict_stage1: assert property (
      !stir_history[2] && current_window_history[2] &&
          cycles_since_raise > 7'd1 |-> verdict_stage1 == verdict_history[2]
  );

  assert_pattern_reader_cross_inv_verdict_stage2: assert property (
      !stir_history[3] && current_window_history[3] &&
          cycles_since_raise > 7'd2 |-> verdict_stage2 == verdict_history[3]
  );

  // done was high on every edge for which the count has not changed. The reader
  // was on the window for as long, if the host has detected its start.
  for (genvar i = 1; i <= FINAL_CYCLE; i++) begin : g_done_history
    assert_pattern_reader_cross_inv_done_seen_while_still: assert property (
        host.still >= 4'(i) |-> done_history[i]
    );
  end
  for (genvar i = 1; i <= FINAL_CYCLE; i++) begin : g_current_window
    assert_pattern_reader_cross_inv_window_current_while_still: assert property (
        host_window_open && host.started && (i <= 4 || host.still >= 4'(i - 4)) &&
        host.started == host.stirred_REG_2 |-> current_window_history[i]
    );
  end

  // Verdict copy of the host, from the sample to the end of the wait
  for (genvar m = 1; m <= FINAL_CYCLE - SAMPLE_CYCLE; m++) begin : g_host_held
    assert_pattern_reader_cross_inv_host_copy_matches_history: assert property (
        host.still == 4'(SAMPLE_CYCLE + m) && !host.verdictFinal &&
            !stir_history[3+m] &&
        host.started == host.stirred_REG_2 |->
          host_held_verdict == (host.started ? verdict_history[3+m] : '0)
    );
  end

  // If the host has detected no start, the reader was not on the window five
  // edges ago
  assert_pattern_reader_cross_inv_no_start_means_elsewhere: assert property (
      host_window_open && cycles_since_raise >= 7'd8 && !host.started |->
          !current_window_history[5]
  );

  assert_pattern_reader_cross_inv_still_count_after_raise: assert property (
      host.still != '0 |-> cycles_since_raise >= 7'(host.still)
  );

  // Parked clock can restart once the verdict is final. The count then
  // becomes stable again, but the host keeps the first copy.
  assert_pattern_reader_cross_inv_final_copy: assert property (
      host.finalNow && !host.verdictFinal && host_window_open |->
        done_history[FINAL_CYCLE-2] &&
            host_held_verdict == (host.started ?
            verdict_history[FINAL_CYCLE-2] : '0) &&
        (host.started || !current_window_history[5] && done_history[5])
  );

  assert_pattern_reader_cross_inv_verdict_at_rise: assert property (
      @(posedge clk)
      verdict_rose |->
          done_history[FINAL_CYCLE-1] &&
          resp_verdict == verdict_history[FINAL_CYCLE-1] ||
        done_history[6] && resp_verdict == '0 && verdict_history[6] == '0
  );

  // Helpers for `assert_pattern_reader_cross_verdict_waits_for_reader_stop`. A
  // reader on the window changes the count on every edge. A clock that never
  // stopped had an edge while the host waited, so the reader started the window
  // later than that. The histories hold the edges and the window at the last
  // clk edges.
  logic tick_history[1:STIR_HISTORY_DEPTH],
      window_history [1:STIR_HISTORY_DEPTH];
  for (genvar i = 1; i <= STIR_HISTORY_DEPTH; i++) begin : g_tick_history
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        tick_history[i] <= 1'b0;
        window_history[i] <= 1'b0;
      end else begin
        tick_history[i] <= i == 1 ? rx_ticked : tick_history[i == 1 ?
            1 : i - 1];
        window_history[i] <= i == 1 ?
            reader_window : window_history[i == 1 ? 1 : i - 1];
      end
    end
  end

  // Edge in the window changes the count, and the window starts on an edge
  assert_pattern_reader_cross_inv_ended_window_tick_stirs: assert property (
      rx_ticked && reader_window |-> verdict_stirred
  );

  assert_pattern_reader_cross_inv_ended_starts_on_tick: assert property (
      is_current_window && !current_window_history[1] |-> rx_ticked
  );
  for (genvar i = 1; i <= FINAL_CYCLE + 1; i++) begin : g_ended_past
    assert_pattern_reader_cross_inv_ended_tick_moves_count: assert property (
        tick_history[i] && window_history[i] |-> stir_history[i]
    );

    assert_pattern_reader_cross_inv_ended_began_on_tick: assert property (
        current_window_history[i] && !current_window_history[i+1] |->
            tick_history[i]
    );

    // While the host window is open, a started reader stays on it, and its own
    // window is open from that start to its end
    assert_pattern_reader_cross_inv_ended_reader_stays_current: assert property (
        host_window_open && current_window_history[i] &&
            cycles_since_raise >= 7'(i) |->
          i == 1 ? is_current_window : current_window_history[i == 1 ?
              1 : i - 1]
    );

    assert_pattern_reader_cross_inv_ended_reader_in_window: assert property (
        host_window_open && reader_window && is_current_window &&
            current_window_history[i] && cycles_since_raise >= 7'(i) |->
            window_history[i]
    );
  end

  // Position of the last edge. An edge that did not wake the clock was preceded
  // by another edge.
  for (genvar s = 0; s < MAX_TICK_GAP_CYCLES; s++) begin : g_last_tick
    assert_pattern_reader_cross_inv_ended_last_tick_place: assert property (
        cycles_without_tick == 4'(s) && cycles_since_reset > 8'(s) |->
            tick_history[s+1]
    );
  end
  for (genvar i = 1; i <= 6; i++) begin : g_tick_run
    logic [1:MAX_TICK_GAP_CYCLES] prior_ticks;
    for (genvar j = 1; j <= MAX_TICK_GAP_CYCLES; j++) begin : g_prior
      assign prior_ticks[j] = tick_history[i+j];
    end

    assert_pattern_reader_cross_inv_ended_tick_before_wake: assert property (
        tick_history[i] && cycles_since_wake >= 4'(i) &&
            cycles_since_reset > 8'(i + MAX_TICK_GAP_CYCLES) |->
            prior_ticks != '0
    );
  end

  // After the host has sent done, a reader still in its window receives only
  // the few edges that close the window, so the count changes no more often
  // than that
  logic [3:0] edges_since_sent;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) edges_since_sent <= '0;
    else if (host_still_sending) edges_since_sent <= '0;
    else if (edges_since_sent != '1) begin
      edges_since_sent <= edges_since_sent + 4'd1;
    end
  end

  assert_pattern_reader_cross_inv_ended_still_only_after_done: assert property (
      host_window_open && host.still != '0 |-> window_done &&
        5'(host.still) <= (host_still_sending ?
            5'(cycles_since_host_end) : 5'(edges_since_sent) + 5'd4)
  );

  assert_pattern_reader_cross_inv_ended_still_bounded_by_sent: assert property (
      host_window_open && host.still > 4'd4 |->
        !host_still_sending && window_done &&
            5'(edges_since_sent) + 5'd4 >= 5'(host.still)
  );
  for (genvar i = 1; i <= FINAL_CYCLE - 4; i++) begin : g_few_edges
    assert_pattern_reader_cross_inv_ended_few_edges_after_done: assert property (
        host_window_open && window_done && !host_still_sending && reader_window &&
            is_current_window && current_window_history[i] &&
        cycles_since_raise >= 7'(i) && edges_since_sent >= 4'(i) |->
          6'(device.stirCount - stir_count_history[i]) <=
              6'(edges_open_after_end)
    );
  end

  // From the answer on every edge samples the arming, so the reader is on the
  // window from the first edge. After done the host waits longer than the
  // distance of two edges, so a start this late has no edge ahead of it.
  logic [3:0] cycles_since_done;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_done <= '0;
    end else begin
      cycles_since_done <= !done_recorded ||
          req_raised ? '0 : cycles_since_done == '1 ?
          '1 : cycles_since_done + 4'd1;
    end
  end

  assert_pattern_reader_cross_inv_ended_reader_takes_window: assert property (
      host_window_open && done_recorded && cycles_since_done != '0 &&
          rx_ticked |-> is_current_window
  );
  for (genvar i = 1; i <= FINAL_CYCLE; i++) begin : g_taken
    assert_pattern_reader_cross_inv_ended_reader_on_window: assert property (
        host_window_open && cycles_since_done > 4'(i) && tick_history[i] |->
            current_window_history[i]
    );
  end

  assert_pattern_reader_cross_inv_ended_still_within_done: assert property (
      host.still != '0 |-> host.still <= cycles_since_done
  );

  assert_pattern_reader_cross_inv_ended_final_long_after_done: assert property (
      @(posedge clk)
      verdict_rose |-> cycles_since_done > 4'(FINAL_CYCLE)
  );

  // Bits sampled at different edges can hide a change only over more edges than
  // this range covers. So the host has detected every change of such a reader,
  // except in the last few cycles.
  for (genvar i = 6; i <= MAX_TICK_GAP_CYCLES + 5; i++) begin : g_unseen
    assert_pattern_reader_cross_inv_ended_no_unseen_stir: assert property (
        host.finalNow && host_window_open && reader_window && is_current_window &&
            host.started |-> !stir_history[i]
    );

    assert_pattern_reader_cross_inv_ended_no_late_stir: assert property (
        verdict_rose && reader_window && is_current_window &&
            current_window_history[6] |-> !stir_history[i+1]
    );
  end

  // `served` crosses through its own Sync3. It is stable around a request.
  // After the arming a stage shows this window as served only once the reader
  // has been on the window for as many edges.
  logic [2:0] served_stages;
  assign served_stages = {host.servedSync, host.servedSync_REG_1,
      host.servedSync_REG};

  // cycles_parked clears one cycle after a restart, and the first edge of that
  // burst can serve a window before then
  assert_pattern_reader_cross_inv_served_sync_parked: assert property (
      @(posedge clk)
      !rx_run && cycles_parked >= 7'd5 |->
          served_stages == {3{device.lastServed}}
  );

  assert_pattern_reader_cross_inv_served_sync_near_raise: assert property (
      @(posedge clk)
      cycles_since_raise <= 7'd1 |-> served_stages == {3{device.lastServed}}
  );

  assert_pattern_reader_cross_inv_served_stage1: assert property (@(posedge clk)
    host_window_open && cycles_since_raise >= 7'd3 &&
        host.servedSync_REG == arm_toggle |->
      is_current_window && current_window_history[1]);

  assert_pattern_reader_cross_inv_served_stage2: assert property (@(posedge clk)
    host_window_open && cycles_since_raise >= 7'd3 &&
        host.servedSync_REG_1 == arm_toggle |->
      is_current_window && current_window_history[1] &&
          current_window_history[2]);

  assert_pattern_reader_cross_inv_served_stage3: assert property (@(posedge clk)
    host_window_open && cycles_since_raise >= 7'd3 &&
        host.servedSync == arm_toggle |->
      is_current_window && current_window_history[1] &&
          current_window_history[2] && current_window_history[3]);

  // Host detects a start when `served` changes between two of its cycles.
  // `served` cannot change until the arming has crossed to the device and back.
  // It then changes to the value of this window and stays.
  assert_pattern_reader_cross_inv_served_prev_at_raise: assert property (
      @(posedge clk)
      cycles_since_raise <= 7'd1 |->
          host.started_servedPrev == device.lastServed
  );

  assert_pattern_reader_cross_inv_served_prev_before_cross: assert property (
      @(posedge clk)
      cycles_since_raise <= 7'd4 |-> host.started_servedPrev == host.servedSync
  );

  assert_pattern_reader_cross_inv_served_prev_awaits: assert property (
      @(posedge clk)
      host_window_open && cycles_since_raise >= 7'd2 && !host.started_flipped |->
        host.started_servedPrev != arm_toggle
  );

  assert_pattern_reader_cross_inv_served_stays: assert property (@(posedge clk)
    host_window_open && cycles_since_raise >= 7'd3 |->
      (!is_current_window || device.lastServed == arm_toggle) &&
      (served_stages[2] != arm_toggle ||
          served_stages[1] == arm_toggle) && (served_stages[1] != arm_toggle ||
          served_stages[0] == arm_toggle));

  assert_pattern_reader_cross_inv_served_flipped: assert property (
      @(posedge clk)
      host_window_open && host.started_flipped |-> cycles_since_raise >= 7'd3 &&
        host.started_servedPrev == arm_toggle &&
            served_stages == {3{arm_toggle}} &&
        is_current_window && current_window_history[1] &&
            current_window_history[2] && current_window_history[3] &&
            current_window_history[4]
  );

  // Largest delay of `served`, with one cycle for each stage and one for a late
  // sample
  logic [1:0] served_history;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) served_history <= '0;
    else served_history <= {served_history[0], device.lastServed};
  end

  assert_pattern_reader_cross_inv_served_stage_delay: assert property (
      served_stages[0] == served_history[0] ||
          served_stages[0] == served_history[1]
  );

  assert_pattern_reader_cross_inv_served_history: assert property (
      host_window_open |->
          (!current_window_history[1] || cycles_since_raise < 8'd4 ||
          served_history[0] == arm_toggle) &&
                 (!current_window_history[2] || cycles_since_raise < 8'd5 ||
                     served_history[1] == arm_toggle)
  );

  assert_pattern_reader_cross_inv_served_on_stage1: assert property (
      host_window_open && current_window_history[2] &&
          cycles_since_raise >= 8'd5 |-> served_stages[0] == arm_toggle
  );

  assert_pattern_reader_cross_inv_served_on_stage2: assert property (
      host_window_open && current_window_history[3] &&
          cycles_since_raise >= 8'd6 |-> served_stages[1] == arm_toggle
  );

  assert_pattern_reader_cross_inv_served_on_stage3: assert property (
      host_window_open && current_window_history[4] &&
          cycles_since_raise >= 8'd7 |-> served_stages[2] == arm_toggle
  );

  // Host counts a start only after `served` has crossed. The reader has
  // then been on the window for four edges.
  assert_pattern_reader_cross_inv_started_after_four_edges: assert property (
      @(posedge clk)
      host_window_open && host.started |->
          current_window_history[1] && current_window_history[2] &&
          current_window_history[3] && current_window_history[4]
  );

  // Helpers for the park flag. They hold at every step, so they have no clock.
  // Each age counts the rx_clk edges that sampled the current input of a Sync3.
  // A Sync3 stage shows that value after enough of these edges.
  logic arm_toggle, host_echo, device_alive, raw_sampled;
  logic [2:0] sent_lanes, arm_age, echo_age, lanes_age, lanes_sample1,
      lanes_sample2;
  logic arm_sample1, arm_sample2, echo_sample1, echo_sample2;
  assign arm_toggle = device.io_cross_armToggle;
  assign host_echo = host.aliveSync;
  assign device_alive = device.io_cross_alive_alive;
  assign sent_lanes = device.io_cross_remoteFuncLanes;
  pattern_reader_cross_age u_age_arm (.clk(rx_clk), .rst, .signal_in(arm_toggle),
      .sampled_edges(arm_age),
    .first_sample(arm_sample1), .second_sample(arm_sample2));
  pattern_reader_cross_age u_age_echo (.clk(rx_clk), .rst, .signal_in(host_echo),
    .sampled_edges(echo_age), .first_sample(echo_sample1),
        .second_sample(echo_sample2));
  pattern_reader_cross_age #(3) u_age_lanes (.clk(rx_clk), .rst,
      .signal_in(sent_lanes),
    .sampled_edges(lanes_age), .first_sample(lanes_sample1),
        .second_sample(lanes_sample2));
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) raw_sampled <= 1'b1;
    else raw_sampled <= device_reads_raw;
  end

  // Host's samples of alive, taken on clk like those of its Sync3
  logic alive_stage1, alive_stage2;

  // High if the echo has changed since the arming last flipped, as oneChange
  // counts it
  logic echo_changed_since_arm;

  // clk edges since rx_clk parked or its source was switched, up to the range
  // of cycles_since_raise
  logic [7:0] cycles_parked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      alive_stage1 <= 1'b0;
      alive_stage2 <= 1'b0;
      echo_changed_since_arm <= 1'b0;
      cycles_parked <= '0;
    end else begin
      alive_stage1 <= device_alive;
      alive_stage2 <= alive_stage1;
      if (host.rxParked_crossMoved) echo_changed_since_arm <= 1'b0;
      else if (host.rxParked_change) echo_changed_since_arm <= 1'b1;
      cycles_parked <= rx_run || clock_moves ? '0 :
                    cycles_parked == '1 ? cycles_parked :
                    cycles_parked + 8'd1;
    end
  end
  logic [2:0] lane_stage1, lane_stage2, lane_stage3;
  assign lane_stage1 = {device.io_engine_remoteFuncLanes_REG_6,
                  device.io_engine_remoteFuncLanes_REG_3,
                  device.io_engine_remoteFuncLanes_REG};
  assign lane_stage2 = {device.io_engine_remoteFuncLanes_REG_7,
                  device.io_engine_remoteFuncLanes_REG_4,
                  device.io_engine_remoteFuncLanes_REG_1};
  assign lane_stage3 = {device.io_engine_remoteFuncLanes_REG_8,
                  device.io_engine_remoteFuncLanes_REG_5,
                  device.io_engine_remoteFuncLanes_REG_2};

  // Sync3 of the arming, and the extra flop after it
  assert_pattern_reader_cross_inv_arm_sync_copy: assert property (
      device.armIn_armLate_REG == arm_sample1 ||
          device.armIn_armLate_REG == arm_sample2
  );

  assert_pattern_reader_cross_inv_arm_sync_stage1: assert property (
      arm_age >= 3'd2 |-> device.armIn_armLate_REG == arm_toggle
  );

  assert_pattern_reader_cross_inv_arm_sync_stage2: assert property (
      arm_age >= 3'd3 |-> device.armIn_armLate_REG_1 == arm_toggle
  );

  assert_pattern_reader_cross_inv_arm_sync_stage3: assert property (
      arm_age >= 3'd4 |-> device.armIn_armLate_REG_2 == arm_toggle
  );

  assert_pattern_reader_cross_inv_arm_sync_late: assert property (
      arm_age >= 3'd5 |-> device.armIn_armLate == arm_toggle
  );

  // Sync3 of the Lane map
  assert_pattern_reader_cross_inv_lanes_sync_copy: assert property (
      ((lane_stage1 ^ lanes_sample1) & (lane_stage1 ^ lanes_sample2)) == '0
  );

  assert_pattern_reader_cross_inv_lanes_sync_stage1: assert property (
      lanes_age >= 3'd2 |-> lane_stage1 == sent_lanes
  );

  assert_pattern_reader_cross_inv_lanes_sync_stage2: assert property (
      lanes_age >= 3'd3 |-> lane_stage2 == sent_lanes
  );

  assert_pattern_reader_cross_inv_lanes_sync_stage3: assert property (
      lanes_age >= 3'd4 |-> lane_stage3 == sent_lanes
  );

  // Age can be high without any edge, if a toggle returns to the value that
  // its Sync3 still holds. So the age of the Lane map is compared with that of
  // the echo, which changes only after the device has sampled it. In a window
  // the Lane map changed before the arming, and oneChange counts echo changes
  // after that.
  assert_pattern_reader_cross_inv_lanes_age_after_echo: assert property (
      host_window_open && cycles_since_raise >= 7'd2 && echo_changed_since_arm &&
          !host.rxParked_crossMoved |->
        lanes_age >= echo_age
  );

  // Alive loop. While a flip is in flight to the host, all stages of the
  // device's Sync3 hold the echo, and the stages of the host fill in order.
  // Once the flip has reached the host, all stages of the host hold it, and the
  // echo fills the stages of the device in order.
  assert_pattern_reader_cross_inv_echo_sync_copy: assert property (
      device.io_cross_alive_REG == echo_sample1 ||
          device.io_cross_alive_REG == echo_sample2
  );

  assert_pattern_reader_cross_inv_echo_sync_stage1: assert property (
      echo_age >= 3'd2 |-> device.io_cross_alive_REG == host_echo
  );

  assert_pattern_reader_cross_inv_echo_sync_stage2: assert property (
      echo_age >= 3'd3 |-> device.io_cross_alive_REG_1 == host_echo
  );

  assert_pattern_reader_cross_inv_echo_sync_stage3: assert property (
      echo_age >= 3'd4 |-> device.io_cross_alive_REG_2 == host_echo
  );

  assert_pattern_reader_cross_inv_echo_sync_fill1: assert property (
      device_alive == host_echo && device.io_cross_alive_REG == host_echo |->
          echo_age >= 3'd1
  );

  assert_pattern_reader_cross_inv_echo_sync_fill2: assert property (
      device_alive == host_echo && device.io_cross_alive_REG_1 == host_echo |->
          echo_age >= 3'd2
  );

  assert_pattern_reader_cross_inv_echo_sync_fill3: assert property (
      device_alive == host_echo && device.io_cross_alive_REG_2 == host_echo |->
          echo_age >= 3'd3
  );

  assert_pattern_reader_cross_inv_echo_in_flight: assert property (
      device_alive != host_echo |-> echo_age >= 3'd4
  );

  assert_pattern_reader_cross_inv_alive_sync_copy: assert property (
      host.aliveSync_REG == alive_stage1 || host.aliveSync_REG == alive_stage2
  );

  assert_pattern_reader_cross_inv_alive_sync_settled: assert property (
      device_alive == host_echo |->
          alive_stage1 == host_echo && alive_stage2 == host_echo &&
        host.aliveSync_REG == host_echo && host.aliveSync_REG_1 == host_echo
  );

  assert_pattern_reader_cross_inv_alive_sync_fill: assert property (
      device_alive != host_echo |->
          (alive_stage2 == device_alive -> alive_stage1 == device_alive) &&
        (host.aliveSync_REG_1 == device_alive -> alive_stage2 == device_alive &&
            alive_stage1 == device_alive)
  );

  // Pace of the loop on a running clock. The device outputs a flip at most five
  // edges after the echo changed, and these edges are at most
  // MAX_TICK_GAP_CYCLES clk edges apart. The flip returns through the host's
  // Sync3 in four clk edges. This is less than the host's wait of 3 x
  // SER_RATIO. So after a restart two echo changes arrive long before a request
  // can, and the host reads the clock as running from then on.
  logic host_echo_q, has_rx_edge, rx_clk_running, alive_sample1, alive_sample2;
  logic [1:0] echo_changes;
  logic [2:0] alive_age;
  logic [8:0] echo_pace_cycles, restart_pace_cycles;

  // MAX_TICK_GAP_CYCLES times `edges` in shifts and additions, as Jasper
  // blackboxes a multiplier
  function automatic logic [8:0] times_max_gap(logic [4:0] edges);
    logic [8:0] partial_sum;
    partial_sum = '0;
    for (int shift = 0; shift < 4; shift++) begin
      if (((MAX_TICK_GAP_CYCLES >> shift) & 1) == 1) begin
        partial_sum = partial_sum + (9'(edges) << shift);
      end
    end
    return partial_sum;
  endfunction
  pattern_reader_cross_age u_age_alive (.clk, .rst, .signal_in(device_alive),
      .sampled_edges(alive_age),
    .first_sample(alive_sample1), .second_sample(alive_sample2));
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) has_rx_edge <= 1'b0;
    else has_rx_edge <= 1'b1;
  end

  // Echo changes since the clock last restarted
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      host_echo_q <= 1'b0;
      echo_changes <= '0;
    end else begin
      host_echo_q <= host_echo;
      if (pace_unknown) begin
        echo_changes <= 2'(host_echo != host_echo_q && !clock_moves);
      end else if (host_echo != host_echo_q && echo_changes != 2'd2) begin
        echo_changes <= echo_changes + 2'd1;
      end
    end
  end
  assign rx_clk_running = rx_run && rx_run_q;
  assign echo_pace_cycles = times_max_gap(5'(echo_age)) + 9'(cycles_since_tick);
  assign restart_pace_cycles =
      times_max_gap(ticks_since_restart) + 9'(cycles_since_tick);

  assert_pattern_reader_cross_inv_park_no_edge_yet: assert property (
      !has_rx_edge |->
          !device_alive && !host_echo && !host_echo_q && echo_changes == '0 &&
          !alive_stage1 &&
        !alive_stage2 && !host.aliveSync_REG && !host.aliveSync_REG_1 &&
        rx_edge_mark == '0 && rx_edge_mark_q == '0 && ticks_since_restart == '0
  );

  assert_pattern_reader_cross_inv_park_cross_moved_time: assert property (
      host.rxParked_crossMoved == (cycles_since_raise == 7'd2)
  );

  assert_pattern_reader_cross_inv_park_restart_time: assert property (
      cycles_since_raise != '1 && !restarted_since_raise |->
          start_is_from_switch || cycles_since_restart == '1 ||
        9'(cycles_since_restart) >=
            9'(REMOTE_LEAD_CYCLES) + 9'(cycles_since_raise)
  );

  // Host's own view after a switch. It counts echo changes from the switch
  // on. One change may still have been in flight at that time, but not two.
  assert_pattern_reader_cross_inv_switch_echo_first: assert property (
      start_is_from_switch && !ran_since_move && !clock_moves && !rx_run &&
          host.rxParked_oneChange
        |-> device_alive == host_echo
  );

  assert_pattern_reader_cross_inv_switch_runs_needs_run: assert property (
      host.rxParked_runs |-> ran_since_move
  );

  assert_pattern_reader_cross_inv_switch_quiet_count: assert property (
      start_is_from_switch && !ran_since_move && cycles_since_move != '1 |->
        host.rxParked_quiet <= cycles_since_move
  );

  assert_pattern_reader_cross_inv_no_raise_while_moving: assert property (
      req_raised |-> !clock_moving
  );

  assert_pattern_reader_cross_inv_switch_quiet_before_turn: assert property (
      start_is_from_switch && rx_clk_running && echo_changes == '0 |->
        host.rxParked_quiet <= 9'(MOVE_LATE_CYCLES) + cycles_since_restart
  );

  assert_pattern_reader_cross_inv_switch_running_known: assert property (
      start_is_from_switch && rx_clk_running && !clock_moves &&
          !host.clockUnsure |->
        !host_reads_parked && echo_changes != '0
  );

  // No restart occurs while a request waits, so a clock that stopped before the
  // request is still stopped
  assert_pattern_reader_cross_inv_no_restart_while_waiting: assert property (
      awaiting_ready |-> !restarted_since_raise
  );

  assert_pattern_reader_cross_inv_alive_stage1: assert property (
      alive_age >= 3'd2 |-> host.aliveSync_REG == device_alive
  );

  assert_pattern_reader_cross_inv_alive_stage2: assert property (
      alive_age >= 3'd3 |-> host.aliveSync_REG_1 == device_alive
  );

  assert_pattern_reader_cross_inv_alive_in_flight_age: assert property (
      device_alive != host_echo |-> alive_age <= 3'd3
  );

  assert_pattern_reader_cross_inv_echo_age_bound: assert property (
      device_alive == host_echo && has_rx_edge |-> echo_age <= 3'd4
  );

  // Limits of the host's quiet count during one turn of the loop
  assert_pattern_reader_cross_inv_pace_quiet_after_turn: assert property (
      rx_clk_running && echo_changes != '0 && device_alive == host_echo &&
          host_echo == host_echo_q |->
        host.rxParked_quiet <= echo_pace_cycles
  );

  assert_pattern_reader_cross_inv_pace_quiet_in_flight: assert property (
      rx_clk_running && echo_changes != '0 && device_alive != host_echo &&
          host_echo == host_echo_q |->
        host.rxParked_quiet <= LOOP_OUT_CYCLES + alive_age
  );

  assert_pattern_reader_cross_inv_pace_quiet_bound: assert property (
      rx_clk_running && echo_changes != '0 |->
          host.rxParked_quiet <= FIRST_ECHO_CYCLES
  );

  // First turn after a restart, which may start anywhere in the loop.
  // rx_clk may be faster than clk, so a turn counts only once clk has sampled
  // it.
  assert_pattern_reader_cross_inv_pace_ticks_before_turn: assert property (
      rx_clk_running && echo_changes == '0 && device_alive == host_echo &&
          host_echo == host_echo_q |->
        ticks_since_restart <= 5'(echo_age)
  );

  assert_pattern_reader_cross_inv_pace_restart_before_turn: assert property (
      rx_clk_running && echo_changes == '0 && device_alive == host_echo &&
          host_echo == host_echo_q |->
        cycles_since_restart <= restart_pace_cycles
  );

  assert_pattern_reader_cross_inv_pace_restart_in_flight: assert property (
      rx_clk_running && echo_changes == '0 && device_alive != host_echo &&
          host_echo == host_echo_q |->
        cycles_since_restart <= LOOP_OUT_CYCLES + alive_age
  );

  assert_pattern_reader_cross_inv_pace_first_turn_bound: assert property (
      rx_clk_running && echo_changes == '0 |->
          cycles_since_restart <= FIRST_ECHO_CYCLES
  );

  assert_pattern_reader_cross_inv_pace_second_turn: assert property (
      rx_clk_running && echo_changes == 2'd1 |->
        cycles_since_restart <= ECHO_CROSSED_CYCLES + host.rxParked_quiet
  );

  assert_pattern_reader_cross_inv_pace_two_turns_by: assert property (
      rx_clk_running && cycles_since_restart >= SECOND_ECHO_CYCLES |->
          echo_changes == 2'd2
  );

  // No arming occurs that early, so the second echo change clears the park flag
  assert_pattern_reader_cross_inv_one_change_unparks: assert property (
      rx_clk_running && echo_changes == 2'd1 |->
          host.rxParked_oneChange || !host_reads_parked
  );

  assert_pattern_reader_cross_inv_two_turns_unparked: assert property (
      rx_clk_running && echo_changes == 2'd2 |-> !host_reads_parked
  );

  // End of a park. oneChange counts only echo changes after the last arming.
  // The device outputs the second flip four edges after the echo that it
  // answers, so the arming has filled every stage of its Sync3.
  assert_pattern_reader_cross_inv_unpark_change_seen: assert property (
      host.rxParked_oneChange |-> echo_changed_since_arm
  );

  assert_pattern_reader_cross_inv_unpark_arm_older: assert property (
      echo_changed_since_arm && !host.rxParked_crossMoved |->
          arm_age >= echo_age
  );

  assert_pattern_reader_cross_inv_unpark_stages_full: assert property (
      host_reads_parked && host.rxParked_change && host.rxParked_oneChange &&
        !host.rxParked_crossMoved |->
        arm_age >= 3'd4 && (!host_window_open || cycles_since_raise < 7'd2 ||
            lanes_age >= 3'd4)
  );

  // Last flip of a stopped clock reaches the host within five clk edges,
  // and the host's quiet count has run since then
  assert_pattern_reader_cross_inv_quiet_since_parked: assert property (
      cycles_parked >= 8'd6 |-> host.rxParked_quiet == 3 * SER_RATIO ||
        9'(host.rxParked_quiet) + 9'd6 >= 9'(cycles_parked)
  );

  // Clock that is parked for long reads as parked. A clock that runs near a
  // request has run since well before it, so it reads as running.
  assert_pattern_reader_cross_inv_long_park_reads_parked: assert property (
      cycles_parked >= LONG_PARK_CYCLES |-> host_reads_parked
  );

  assert_pattern_reader_cross_inv_near_request_not_parked: assert property (
      cycles_since_raise != '1 && rx_run_q && !restarted_since_raise |->
        !host_reads_parked && (cycles_since_raise == '0 || !host_reads_parked_q)
  );

  // Window of this model equals the window of the host
  assert_pattern_reader_cross_inv_window_open_matches_host: assert property (
      host_window_open == host.armed
  );

  // For every requester the window starts at the answer
  assert_pattern_reader_cross_inv_window_as_requester_sees: assert property (
      u_host.window_open == req_answered &&
          u_host.done_seen == (req_answered && window_done) &&
        host_window_open == (awaiting_ready ||
            req_answered) && !(awaiting_ready && req_answered)
  );

  // After the answer every stage holds the arming and the Lane map, unless the
  // device reads raw. A clock that stopped before it could fill the stages
  // reads as parked by then.
  assert_pattern_reader_cross_inv_running_read_stages_full: assert property (
      !device_reads_raw && req_answered |->
        arm_age >= 3'd4 && device.armIn_armLate == arm_toggle &&
            lanes_age >= 3'd4
  );

  // Host is not ready before the arming has flipped. From the answer on the
  // reader is on this window, or the device reads the arming raw.
  assert_pattern_reader_cross_inv_ready_after_arming: assert property (
      req_accepted |-> cycles_since_raise >= 8'd2
  );

  assert_pattern_reader_cross_inv_answer_reader_on_window: assert property (
      req_answered |-> is_current_window || device_reads_raw
  );

  assert_pattern_reader_cross_inv_wait_matches_opening: assert property (
      awaiting_ready == host.opening
  );

  // Helpers for a clean run. In a window the arming flips once, so the extra
  // flop receives it only from a full Sync3 or raw. From the edge at which the
  // device detects the arming, it passes the host's Lane map to the reader, on
  // every step that can have an edge.
  //
  // If the clock stops before it serves an arming, that arming applies to the
  // next window while the old map still fills the Sync3. The clock then stays
  // parked until the host reads it as parked and passes the map raw.
  assert_pattern_reader_cross_inv_clean_late_flop_differs: assert property (
      arm_age <= 3'd3 && !(raw_sampled && arm_age != '0) |->
          device.armIn_armLate != arm_toggle
  );

  assert_pattern_reader_cross_inv_clean_window_late_differs: assert property (
      host_window_open && cycles_since_raise >= 7'd3 && arm_age <= 3'd3 &&
          !(raw_sampled && arm_age != '0)
        |-> device.armIn_armLate != arm_toggle
  );

  assert_pattern_reader_cross_inv_clean_device_lanes: assert property (
      host_window_open && cycles_since_raise >= 7'd3 &&
          device.armIn == arm_toggle && rx_run |->
        device.io_engine_remoteFuncLanes == sent_lanes
  );

  assert_pattern_reader_cross_inv_clean_served: assert property (
      is_current_window && host_window_open && cycles_since_raise >= 7'd3 |->
        device.armIn == arm_toggle && device.lastServed == arm_toggle
  );

  // Helpers for a word in the window. Once sent, the arming belongs to this
  // window, and the device has not served it until the reader starts it. The
  // reader's window then stays open until the local done.
  assert_pattern_reader_cross_inv_word_window_bound: assert property (
      host_window_open && cycles_since_raise >= 7'd3 |->
          window_of_arming[arm_toggle] == request_number
  );

  assert_pattern_reader_cross_inv_word_window_unserved: assert property (
      host_window_open && cycles_since_raise >= 7'd3 && !is_current_window |->
          device.lastServed != arm_toggle
  );

  assert_pattern_reader_cross_inv_word_window_stays_open: assert property (
      is_current_window && host_window_open && !window_done &&
          cycles_since_raise >= 7'd3 |-> reader_window
  );

  // Helpers for an arming on a running clock. The device serves an arming on
  // the edge at which it detects it. So a clock that has run since well before
  // the request has served the last arming, and the host has received that. The
  // arming of this window then flips after the Lane map changed, so the map
  // fills each stage first. A clock that runs near a request has run since
  // before it.
  logic arm_at_raise;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) arm_at_raise <= 1'b0;
    else if (req_raised) arm_at_raise <= arm_toggle;
  end

  // Each clk edge on a running clock either adds to cycles_since_tick or ticks,
  // and a tick counts as MAX_TICK_GAP_CYCLES through the age. So age and gap
  // bound the clk edges since the arming flipped, or since a later restart. An
  // edge on the step in which the arming flips samples the old value, which
  // adds one.
  logic [8:0] cycles_since_arming;
  assign cycles_since_arming =
      9'(cycles_since_raise) - 9'd2 < 9'(cycles_since_restart) ?
    9'(cycles_since_raise) - 9'd2 : 9'(cycles_since_restart);

  assert_pattern_reader_cross_inv_arm_pace: assert property (
      rx_clk_running && cycles_since_raise >= 7'd2 && arm_age != 3'd7 |->
        cycles_since_arming <=
            times_max_gap(5'(arm_age)) + 9'(cycles_since_tick) + 9'd1
  );

  assert_pattern_reader_cross_inv_arm_served_running: assert property (
      rx_clk_running && cycles_since_restart >= ARMING_SERVED_CYCLES + 7 &&
          cycles_since_raise >= ARMING_SERVED_CYCLES |->
        device.lastServed == arm_toggle && host.servedSync == arm_toggle
  );

  // Stop freezes this state. A clock that ran as long as above since the
  // arming flipped has served it. For a clock that ran less, the age gives the
  // bound.
  assert_pattern_reader_cross_inv_arm_served_stopped: assert property (
      !rx_run &&
          9'(cycles_since_restart) >=
          9'(cycles_parked) + 9'(ARMING_SERVED_CYCLES + 8) &&
        9'(cycles_since_raise) >=
            9'(cycles_parked) + 9'(ARMING_SERVED_CYCLES + 1) |->
        device.lastServed == arm_toggle && host.servedSync == arm_toggle
  );

  // Arming flips only once `served` has returned for the last one. So on
  // the way to the device and back, each stage that holds the arming follows a
  // stage that holds it too, whatever the clock does in between.
  logic [2:0] served_age;
  logic served_sample1, served_sample2;
  pattern_reader_cross_age u_age_served (.clk, .rst,
      .signal_in(device.lastServed),
    .sampled_edges(served_age), .first_sample(served_sample1),
        .second_sample(served_sample2));

  assert_pattern_reader_cross_inv_served_sync_copy: assert property (
      host.servedSync_REG == served_sample1 ||
          host.servedSync_REG == served_sample2
  );

  assert_pattern_reader_cross_inv_served_chain_order: assert property (
      (device_reads_raw ||
        (device.lastServed != arm_toggle || device.armIn_armLate == arm_toggle) &&
        (device.armIn_armLate != arm_toggle ||
            device.armIn_armLate_REG_2 == arm_toggle) &&
        (device.armIn_armLate_REG_2 != arm_toggle ||
          device.armIn_armLate_REG_1 == arm_toggle) &&
        (device.armIn_armLate_REG_1 != arm_toggle ||
          device.armIn_armLate_REG == arm_toggle && arm_sample2 == arm_toggle) &&
        (device.armIn_armLate_REG != arm_toggle || arm_sample1 == arm_toggle) &&
        (arm_sample2 != arm_toggle || arm_sample1 == arm_toggle)) &&
      (served_stages[2] != arm_toggle || served_stages[1] == arm_toggle) &&
      (served_stages[1] != arm_toggle ||
          served_stages[0] == arm_toggle && served_sample2 == arm_toggle) &&
      (served_stages[0] != arm_toggle ||
          served_sample1 == arm_toggle) && (served_sample2 != arm_toggle ||
          served_sample1 == arm_toggle) &&
      (served_sample1 != arm_toggle || device.lastServed == arm_toggle)
  );

  // After a switch of the source the host itself has waited until the last
  // arming was served
  assert_pattern_reader_cross_inv_switch_served: assert property (
      switched_since_raise && !clock_moves && !host.clockUnsure &&
          start_is_from_switch &&
        (rx_clk_running || cycles_parked < 8'd5) |->
            host.servedSync == arm_toggle
  );

  // Length of that wait. The host counts echo changes from the switch on, or
  // from the arming if that flipped a little later. Two changes show that the
  // clock runs, and it has then served the last arming too.
  logic [1:0] unsure_echo_changes;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) unsure_echo_changes <= '0;
    else if (clock_moves || host.rxParked_crossMoved) unsure_echo_changes <= '0;
    else if (host.rxParked_change && unsure_echo_changes != 2'd2) begin
      unsure_echo_changes <= unsure_echo_changes + 2'd1;
    end
  end
  wire clock_is_unsure = host.clockUnsure && !clock_moves;

  assert_pattern_reader_cross_inv_unsure_change: assert property (
      host.rxParked_change == (host_echo != host_echo_q)
  );

  assert_pattern_reader_cross_inv_unsure_turns: assert property (
      clock_is_unsure |->
          (unsure_echo_changes == '0 || host.rxParked_oneChange) &&
        (unsure_echo_changes != 2'd2 || host.rxParked_runs)
  );

  assert_pattern_reader_cross_inv_unsure_older_than_restart: assert property (
      host.clockUnsure |->
          cycles_since_raise == '1 || cycles_since_raise >= cycles_since_restart
  );

  // Without an echo change the quiet count advances together with the count
  // since the restart
  assert_pattern_reader_cross_inv_unsure_quiet_still: assert property (
      clock_is_unsure && unsure_echo_changes == '0 |->
        9'(cycles_since_restart) <= 9'(host.rxParked_quiet) + 9'd4
  );

  assert_pattern_reader_cross_inv_unsure_quiet_no_turn: assert property (
      clock_is_unsure && rx_clk_running && unsure_echo_changes == '0 |->
        cycles_since_restart <= FIRST_ECHO_CYCLES ||
        9'(cycles_since_restart) <= 9'(host.rxParked_quiet) + 9'd4
  );

  assert_pattern_reader_cross_inv_unsure_quiet_one_turn: assert property (
      clock_is_unsure && rx_clk_running && unsure_echo_changes == 2'd1 |->
        9'(cycles_since_restart) <=
            9'(host.rxParked_quiet) + 9'(FIRST_ECHO_CYCLES + 5)
  );
  localparam int UNSURE_RUN_LIMIT_CYCLES = SECOND_ECHO_CYCLES + 2;

  assert_pattern_reader_cross_inv_unsure_run_bound: assert property (
      clock_is_unsure && rx_clk_running |->
          cycles_since_restart <= UNSURE_RUN_LIMIT_CYCLES
  );

  assert_pattern_reader_cross_inv_unsure_stop_bound: assert property (
      clock_is_unsure && !rx_run |->
        9'(cycles_since_restart) <=
            9'(cycles_parked) + 9'(UNSURE_RUN_LIMIT_CYCLES + 2)
  );

  assert_pattern_reader_cross_inv_hold_bound_moving: assert property (
      new_req_waiting && !req_raised && clock_moving && !clock_moves |->
        cycles_held <= 9'(cycles_since_move) + 9'd2
  );

  assert_pattern_reader_cross_inv_hold_bound_restart: assert property (
      new_req_waiting && !req_raised && !clock_moves |->
        cycles_held <= 9'(cycles_since_restart) + 9'(MOVE_LATE_CYCLES + 2)
  );

  // Request is held for the echo only if the clock restarted recently or
  // never ran
  assert_pattern_reader_cross_inv_hold_for_echo: assert property (
      new_req_waiting && !req_raised && !clock_moves |->
        rx_clk_running ? cycles_since_restart <= ECHO_LIMIT_CYCLES :
        cycles_since_restart == '1 ? cycles_held <= 9'(cycles_parked) :
        9'(cycles_since_restart) <=
            9'(cycles_parked) + 9'(ECHO_LIMIT_CYCLES + 2)
  );

  // From the first request after the switch on, the start that the switch
  // caused is older than the request
  assert_pattern_reader_cross_inv_restart_before_request: assert property (
      start_is_from_switch && !switched_since_raise &&
          cycles_since_raise != '1 |->
        cycles_since_restart == '1 ||
            9'(cycles_since_restart) >= 9'(cycles_since_raise)
  );

  // Host's view of the clock around a switch of the source
  assert_pattern_reader_cross_inv_move_quiet_count: assert property (
      cycles_since_move != '1 |->
          host.rxParked_quiet <= 9'(cycles_since_move) + 9'd1
  );

  assert_pattern_reader_cross_inv_move_not_parked: assert property (
      clock_moving && !host_reads_parked_q |-> !host_reads_parked
  );

  assert_pattern_reader_cross_inv_move_quiet_since_raise: assert property (
      switched_since_raise && cycles_since_raise != '1 |->
        host.rxParked_quiet <= 9'(cycles_since_raise) + 9'd1
  );

  assert_pattern_reader_cross_inv_move_quiet_since_restart: assert property (
      switched_since_raise && start_is_from_switch && rx_clk_running |->
        host.rxParked_quiet <=
            9'(cycles_since_restart) + 9'(MOVE_LATE_CYCLES + 2)
  );

  // Switch of the source clears cycles_parked, so the time since the clock
  // stopped has its own count
  logic [7:0] cycles_stopped;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_stopped <= '0;
    end else begin
      cycles_stopped <= rx_run ? '0 : cycles_stopped == '1 ? cycles_stopped :
                          cycles_stopped + 8'd1;
    end
  end

  // Select of the device. Its chain clears in order, and only while the host
  // does not request raw. The Sync3 of the echo fills like the others, starting
  // from 1.
  logic [2:0] raw_age;
  logic raw_sample1, raw_sample2;
  pattern_reader_cross_age #(.INIT(1'b1)) u_age_raw (.clk, .rst,
      .signal_in(device_reads_raw),
    .sampled_edges(raw_age), .first_sample(raw_sample1),
        .second_sample(raw_sample2));

  assert_pattern_reader_cross_inv_raw_chain_order: assert property (
      (device.raw_REG -> device.raw_REG_1) &&
          (device.raw_REG_1 -> device_reads_raw) &&
      (host.readRaw -> device.raw_REG)
  );

  assert_pattern_reader_cross_inv_raw_sync_copy: assert property (
      host.rawSync_REG == raw_sample1 || host.rawSync_REG == raw_sample2
  );

  assert_pattern_reader_cross_inv_raw_sync_stage1: assert property (
      raw_age >= 3'd2 |-> host.rawSync_REG == device_reads_raw
  );

  assert_pattern_reader_cross_inv_raw_sync_stage2: assert property (
      raw_age >= 3'd3 |-> host.rawSync_REG_1 == device_reads_raw
  );

  assert_pattern_reader_cross_inv_raw_sync_stage3: assert property (
      raw_age >= 3'd4 |-> host.rawSync == device_reads_raw
  );

  // The host requests raw only on a parked clock, and in reset. It ends the
  // request one cycle after it reads that clock as running.
  assert_pattern_reader_cross_inv_raw_asked_parked: assert property (
      host.readRaw |->
          host_reads_parked || host_reads_parked_q || cycles_since_reset == '0
  );

  // Clock that the host reads as parked near a request is stopped, with no
  // flip in flight. If the clock ran long enough before it stopped, the host
  // had read it as running, and the flips that were still in flight then keep
  // the quiet count low.
  assert_pattern_reader_cross_inv_raw_parked_two_turns: assert property (
      has_rx_edge && !rx_run &&
        9'(cycles_since_restart) >=
            9'(cycles_stopped) + 9'(SECOND_ECHO_CYCLES + 2) |->
            echo_changes == 2'd2
  );

  // In the cycle in which the next run starts, the counts still show the last
  // run
  wire known = !rx_restarted && (echo_changes == 2'd2 ||
               start_is_from_switch && ran_since_move && !clock_moves &&
                   !host.clockUnsure);

  assert_pattern_reader_cross_inv_raw_echo_in_flight: assert property (
      known && device_alive != host_echo |-> !host_reads_parked &&
        (host_echo != host_echo_q ||
            host.rxParked_quiet <= LOOP_OUT_CYCLES + alive_age)
  );

  assert_pattern_reader_cross_inv_raw_echo_landing: assert property (
      known && host_echo != host_echo_q |->
          !host_reads_parked && host.rxParked_quiet <= FIRST_ECHO_CYCLES
  );

  assert_pattern_reader_cross_inv_raw_echo_settled: assert property (
      !rx_run && cycles_stopped >= 8'd5 |->
          device_alive == host_echo && host_echo == host_echo_q
  );

  assert_pattern_reader_cross_inv_raw_parked_at_rest: assert property (
      host_reads_parked && cycles_since_raise != '1 && !restarted_since_raise &&
          !rx_restarted |->
        !rx_run && device_alive == host_echo && host_echo == host_echo_q
  );

  // Device selects raw only after the host requests it
  assert_pattern_reader_cross_inv_raw_up_only_asked: assert property (
      device_reads_raw && !device_reads_raw_q |-> host.readRaw && !read_raw_q
  );

  assert_pattern_reader_cross_inv_raw_asked_at_rest: assert property (
      host.readRaw && !read_raw_q |->
          host_reads_parked_q && !rx_run && !rx_restarted && !rx_ticked
  );

  // So raw is selected on a stopped clock, and the host continues to read the
  // clock as parked, unless it has only just started. By the time a clock has
  // run long enough for a request, the echo of raw has returned.
  assert_pattern_reader_cross_inv_raw_new_at_rest: assert property (
      device_reads_raw && raw_age <= 3'd3 |-> rx_restarted ||
        cycles_since_restart <= 8'(raw_age) + 8'd1 ||
        !rx_run && host_reads_parked && device_alive == host_echo &&
            host_echo == host_echo_q
  );

  assert_pattern_reader_cross_inv_raw_unseen_at_rest: assert property (
      device_reads_raw && !host.rawSync |->
          rx_restarted || cycles_since_restart <= 8'd4 ||
        !rx_run && host_reads_parked
  );

  assert_pattern_reader_cross_inv_raw_new_after_switch: assert property (
      device_reads_raw && raw_age <= 3'd3 && switched_since_raise |->
          clock_moves || host.clockUnsure
  );

  // Host reads a clock that runs near a request as running well before that
  // request, so the chain is clear
  assert_pattern_reader_cross_inv_raw_down_near_request: assert property (
      cycles_since_raise != '1 && rx_run_q && !restarted_since_raise |->
          !device_reads_raw
  );

  // While the chain clears, every stage holds the arming and the Lane map of
  // the open window, and neither changes
  assert_pattern_reader_cross_inv_raw_releasing_arm_full: assert property (
      device_reads_raw && !host.readRaw |-> arm_age >= 3'd4
  );

  assert_pattern_reader_cross_inv_raw_releasing_lanes_full: assert property (
      device_reads_raw && !host.readRaw && host_window_open &&
          cycles_since_raise >= 8'd2 |-> lanes_age >= 3'd4
  );

  // Host's copies follow its values while the select is high. In that time
  // the arming flips only if the host requests raw at that moment. The Lane map
  // of a new window is valid ahead of that arming.
  assert_pattern_reader_cross_inv_raw_arming_soon_parked: assert property (
      host.armSoon && (device_reads_raw || host_reads_parked) |->
          host_reads_parked && !rx_run &&
        device_alive == host_echo && host_echo == host_echo_q
  );

  // If the clock had started so late before the request that the host reads it
  // as running only now, the arming would flip without its copy. The copy would
  // keep the old value, and the arming would arrive through the synchronizer.
  // `assume_pattern_reader_cross_req_long_after_restart` excludes this case.
  assert_pattern_reader_cross_inv_raw_arming_now_parked: assert property (
      host.armNow && device_reads_raw |-> host.readRaw && host_reads_parked
  );

  assert_pattern_reader_cross_inv_raw_arm_matches: assert property (
      device_reads_raw |-> raw_arm == arm_toggle
  );

  assert_pattern_reader_cross_inv_raw_lanes_match: assert property (
      device_reads_raw && host_window_open && cycles_since_raise != '0 |->
          raw_lanes == sent_lanes
  );

  assert_pattern_reader_cross_inv_raw_arm_sampled: assert property (
      arm_age != '0 && raw_sampled |-> device.armIn_armLate == arm_toggle
  );

  // Time in which the chain clears, on a running clock and on one that stopped
  // first. It clears like a Sync3, by the edges that sampled the end of the
  // host's request.
  logic [2:0] read_age;
  logic read_sample1, read_sample2;
  pattern_reader_cross_age #(.INIT(1'b1)) u_age_read (.clk(rx_clk), .rst,
    .signal_in(host.readRaw), .sampled_edges(read_age),
        .first_sample(read_sample1), .second_sample(read_sample2));
  logic [7:0] cycles_since_release;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_release <= '0;
    end else begin
      cycles_since_release <= host.readRaw ?
          '0 : cycles_since_release == '1 ?
          cycles_since_release : cycles_since_release + 8'd1;
    end
  end

  assert_pattern_reader_cross_inv_raw_release_stage1: assert property (
      !host.readRaw && read_age >= 3'd2 |-> !device.raw_REG
  );

  assert_pattern_reader_cross_inv_raw_release_stage2: assert property (
      !host.readRaw && read_age >= 3'd3 |-> !device.raw_REG_1
  );

  assert_pattern_reader_cross_inv_raw_release_stage3: assert property (
      !host.readRaw && read_age >= 3'd4 |-> !device_reads_raw
  );

  assert_pattern_reader_cross_inv_raw_release_pace: assert property (
      rx_clk_running && !host.readRaw && read_age != 3'd7 |->
        (cycles_since_release < cycles_since_restart ?
            cycles_since_release : 9'(cycles_since_restart)) <=
          times_max_gap(5'(read_age)) + 9'(cycles_since_tick) + 9'd1
  );

  assert_pattern_reader_cross_inv_raw_release_done: assert property (
      rx_clk_running && cycles_since_restart >= 8'(SECOND_ECHO_CYCLES + 1) |->
        !host.readRaw &&
            9'(cycles_since_release) + 9'(SECOND_ECHO_CYCLES + 1) >=
            9'(cycles_since_restart)
  );

  assert_pattern_reader_cross_inv_raw_down_by_echo_limit: assert property (
      rx_clk_running && cycles_since_restart >= ECHO_LIMIT_CYCLES - 4 |->
          !device_reads_raw
  );

  assert_pattern_reader_cross_inv_raw_stop_bound: assert property (
      device_reads_raw && !host_reads_parked && !rx_run &&
          cycles_since_restart != '1 |->
        9'(cycles_since_restart) <=
            9'(cycles_parked) + 9'(ECHO_LIMIT_CYCLES + 2)
  );

  // Each arming that the device serves corresponds to one flip by the host
  assert_pattern_reader_cross_inv_raw_arming_count: assert property (
      2'(arming_count + 2'(arm_toggle != arm_toggle_q)) ==
          2'(start_count + 2'(device.lastServed != arm_toggle))
      && device.lastServed == start_count[0]
  );

  assert_pattern_reader_cross_inv_arm_at_raise: assert property (
      host_window_open && cycles_since_raise <= 7'd1 && (rx_run ||
          cycles_parked < 7'd5) |->
        device.lastServed == arm_toggle && host.servedSync == arm_toggle &&
            arm_toggle == arm_at_raise
  );

  // Clock has run without a stop since the request
  wire ran_since_raise = rx_run && rx_run_q && !restarted_since_raise;

  assert_pattern_reader_cross_inv_arm_moved_running: assert property (
      host_window_open && cycles_since_raise >= 7'd2 && ran_since_raise |->
          arm_toggle != arm_at_raise
  );

  assert_pattern_reader_cross_inv_lanes_older_than_arm: assert property (
      host_window_open && cycles_since_raise >= 7'd2 && ran_since_raise |->
          lanes_age >= arm_age
  );

  // Clock stopped after the arming flipped, and has not restarted
  wire stopped_after_arming = !rx_run && !restarted_since_raise &&
      cycles_since_raise != '1 &&
                      9'(cycles_since_raise) >= 9'(cycles_stopped) + 9'd3;

  assert_pattern_reader_cross_inv_arm_pace_after_raise: assert property (
      cycles_since_raise >= 8'd2 && ran_since_raise && arm_age != 3'd7 |->
        9'(cycles_since_raise) - 9'd2 <=
            times_max_gap(5'(arm_age)) + 9'(cycles_since_tick) + 9'd1
  );

  assert_pattern_reader_cross_inv_arm_pace_stopped: assert property (
      stopped_after_arming && arm_age != 3'd7 |->
        9'(cycles_since_raise) - 9'd3 - 9'(cycles_stopped) <=
          times_max_gap(5'(arm_age)) + 9'(MAX_TICK_GAP_CYCLES) + 9'd1
  );

  assert_pattern_reader_cross_inv_arm_kept_stopped: assert property (
      host_window_open && stopped_after_arming |->
          arm_toggle != arm_at_raise && lanes_age >= arm_age
  );

  // doneToggle flips once per window, at the local done. Every edge that
  // `fresh` counts has sampled it, so the device's Sync3 shows the done only
  // after the flip.
  logic [2:0] done_age;
  logic done_sample1, done_sample2;
  pattern_reader_cross_age u_age_done (.clk(rx_clk), .rst,
    .signal_in(host.doneToggle), .sampled_edges(done_age),
        .first_sample(done_sample1), .second_sample(done_sample2));

  assert_pattern_reader_cross_inv_done_toggle_pair: assert property (
      (host.doneToggle != arm_toggle) ==
        ((host.armed && !host.doneSeen) != (host.armSoon || host.armNow))
  );

  assert_pattern_reader_cross_inv_done_toggle_differs: assert property (
      window_armed && !window_done && cycles_since_raise >= 7'd3 |->
          host.doneToggle != arm_toggle
  );

  assert_pattern_reader_cross_inv_done_sync_copy: assert property (
      device.doneIn_REG == done_sample1 || device.doneIn_REG == done_sample2
  );

  assert_pattern_reader_cross_inv_done_sync_stage1: assert property (
      done_age >= 3'd2 |-> device.doneIn_REG == host.doneToggle
  );

  assert_pattern_reader_cross_inv_done_sync_stage2: assert property (
      done_age >= 3'd3 |-> device.doneIn_REG_1 == host.doneToggle
  );

  assert_pattern_reader_cross_inv_done_sync_stage3: assert property (
      done_age >= 3'd4 |-> device.doneIn == host.doneToggle
  );

  assert_pattern_reader_cross_inv_done_age_over_fresh: assert property (
      is_current_window && window_armed && !window_done |->
          done_age > 3'(device.fresh)
  );

  // While the reader is on an open window, every edge passes the host's Lane
  // map to it, and no edge passes a done ahead of the local one. The host keeps
  // the window armed, and the reader starts it only once the arming has
  // flipped.
  assert_pattern_reader_cross_inv_window_is_armed: assert property (
      host_window_open |-> window_armed
  );

  assert_pattern_reader_cross_inv_current_after_raise: assert property (
      is_current_window && host_window_open |-> cycles_since_raise >= 7'd2
  );

  assert_pattern_reader_cross_inv_no_done_before_ours: assert property (
      is_current_window && host_window_open && !window_done |-> !rx_done
  );

  assert_pattern_reader_cross_inv_reader_has_lane_map: assert property (
      is_current_window && host_window_open |-> reader_lanes_q == sent_lanes
  );

  assert_pattern_reader_cross_inv_no_lane_map_move: assert property (
      is_current_window && host_window_open |-> !lanes_moved
  );

  assert_pattern_reader_cross_inv_no_early_done: assert property (
      is_current_window && host_window_open |-> !done_came_early
  );


  // Helpers for closing the window. Once the host has sent everything, the done
  // and arming toggles are equal if the host ended the window. The device has
  // then served the arming or still differs from it, since nothing else changes
  // either toggle. Every counted edge sampled both toggles while they were
  // stable, so a done or a new start reaches the reader within five edges.
  assert_pattern_reader_cross_inv_close_host_count: assert property (
      7'(cycles_since_host_end) <= cycles_since_raise
  );

  assert_pattern_reader_cross_inv_close_done_not_taken: assert property (
      reader_window |-> !device.doneTaken
  );

  assert_pattern_reader_cross_inv_close_fresh_count: assert property (
      reader_window |-> edges_open_after_end >= 4'd3 ? device.fresh == 2'd3 :
        4'(device.fresh) >= edges_open_after_end
  );

  assert_pattern_reader_cross_inv_close_done_toggle: assert property (
      window_done && cycles_since_raise >= 7'd3 |->
          host.doneToggle == arm_toggle
  );

  assert_pattern_reader_cross_inv_close_window_bound: assert property (
      reader_window && cycles_since_raise >= 7'd3 |->
          window_of_arming[arm_toggle] == request_number
  );

  assert_pattern_reader_cross_inv_close_served: assert property (
      reader_window && is_current_window && cycles_since_raise >= 7'd3 |->
        device.armIn == arm_toggle && device.lastServed == arm_toggle
  );

  // If the clock is switched in the cycle in which the arming would flip, the
  // arming keeps its value. The request was dropped by then, so its window is
  // closed. The reader may still be in an older window, to which the toggle
  // belonged.
  logic arming_held_back;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) arming_held_back <= 1'b0;
    else if (req_raised) arming_held_back <= 1'b0;
    else if (cycles_since_raise == 8'd1) begin
      arming_held_back <= clock_moves && !host.lastUnserved;
    end
  end

  assert_pattern_reader_cross_inv_close_arming_held: assert property (
      arming_held_back |-> window_done && !host_window_open
  );

  cover_pattern_reader_cross_arming_held_by_switch: cover property (
      arming_held_back && reader_window && !is_current_window
  );

  assert_pattern_reader_cross_inv_close_unserved: assert property (
      reader_window && !is_current_window && cycles_since_raise >= 7'd3 &&
          !arming_held_back |->
        device.lastServed != arm_toggle
  );

  assert_pattern_reader_cross_inv_close_toggle_age: assert property (
      reader_window && edges_open_after_end != '0 &&
          edges_open_after_end <= 4'd7 |->
        4'(is_current_window ? done_age : arm_age) >= edges_open_after_end
  );

  // Requester that holds done waits for verdict_final. The host samples the
  // verdict on its own clock, so verdict_final arrives whatever rx_clk does. A
  // reader that still compares delays it until it stops, and the device can
  // delay it when it stops reading raw. The bound is loose compared with the 8
  // ms of a state.
  localparam int VERDICT_LIMIT_CYCLES = 4096;
  logic verdict_awaited;
  logic [12:0] cycles_awaited;
  assign verdict_awaited = req_answered && done &&
      !(verdict_final && resp_valid);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_awaited <= '0;
    else if (verdict_awaited) begin
      cycles_awaited <= cycles_awaited == '1 ?
      cycles_awaited : cycles_awaited + 13'd1;
    end else begin
      cycles_awaited <= '0;
    end
  end

  // Helpers for the bound. After the host has sent done, stirs occur on the
  // edges in which the old window of the reader closes and settles, on one
  // start, and on the edges of the new window. Each stir can restart the host's
  // wait, and can do so twice if the bits of the count arrive a cycle apart.
  logic [4:0] stirring_edges, stirs_sampled;
  always_ff @(posedge rx_clk or posedge host_still_sending) begin
    if (host_still_sending) stirring_edges <= '0;
    else if ((rx_start || reader_window ||
        reader_window_q) && stirring_edges != '1) begin
      stirring_edges <= stirring_edges + 5'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) stirs_sampled <= '0;
    else if (cycles_since_host_end != HOST_SEND_CYCLES) stirs_sampled <= '0;
    else if (verdict_stirred && stirs_sampled != '1) begin
      stirs_sampled <= stirs_sampled + 5'd1;
    end
  end

  // Stirs of a closing window so far. This limit applies ahead of this window's
  // start, and again after it.
  logic [4:0] close_stirs_left;
  assign close_stirs_left = reader_window ?
      5'(edges_open_after_end) : reader_window_q ?
      5'(WINDOW_CLOSE_EDGES) + 5'd1 :
                     5'(WINDOW_CLOSE_EDGES) + 5'd2;

  assert_pattern_reader_cross_inv_live_stirring_edges: assert property (
      !host_still_sending && window_done && host_window_open |->
        stirring_edges <= (is_current_window ?
            5'(WINDOW_CLOSE_EDGES) + 5'd3 : 5'd0) + close_stirs_left
  );

  // The two counts use different clocks. So the first helper covers what one
  // control clock adds, and the second one the sum at the start of that clock.
  logic [4:0] stirring_edges_q;
  logic counted_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {stirring_edges_q, counted_q} <= '0;
    end else begin
      {stirring_edges_q, counted_q} <= {stirring_edges,
          cycles_since_host_end == HOST_SEND_CYCLES};
    end
  end

  assert_pattern_reader_cross_inv_live_edges_per_cycle: assert property (
      counted_q && cycles_since_host_end == HOST_SEND_CYCLES |->
          stirring_edges >= stirring_edges_q &&
        (!verdict_stirred || stirring_edges > stirring_edges_q ||
            stirring_edges == '1)
  );

  assert_pattern_reader_cross_inv_live_stirs_sum: assert property (
      counted_q && cycles_since_host_end == HOST_SEND_CYCLES && window_done &&
          host_window_open |->
        stirs_sampled <= stirring_edges_q + 5'd1
  );

  assert_pattern_reader_cross_inv_live_stirs_sampled: assert property (
      @(posedge clk)
      cycles_since_host_end == HOST_SEND_CYCLES && window_done &&
          host_window_open |->
        stirs_sampled + 5'(verdict_stirred) <= stirring_edges + 5'd1
  );

  // Causes that restart the wait, which are a stir, the select and the reader's
  // start
  logic restarted_by_stir, restarted_by_select, restarted_by_start;
  logic [6:0] stir_restarts;
  logic [7:0] select_restarts;
  logic [1:0] start_restarts;
  assign restarted_by_stir = count_stage2 != host.stirred_REG;
  assign restarted_by_select = host.rawSync != host.stirred_REG_1;
  assign restarted_by_start = host.started != host.stirred_REG_2;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      stir_restarts <= '0;
      select_restarts <= '0;
      start_restarts <= '0;
    end else if (!verdict_awaited) begin
      stir_restarts <= '0;
      select_restarts <= '0;
      start_restarts <= '0;
    end else begin
      if (restarted_by_stir && stir_restarts != '1) begin
        stir_restarts <= stir_restarts + 7'd1;
      end
      if (restarted_by_select && select_restarts != '1) begin
        select_restarts <= select_restarts + 8'd1;
      end
      if (restarted_by_start && start_restarts != '1) begin
        start_restarts <= start_restarts + 2'd1;
      end
    end
  end

  // Stirs that reached the last stage of the count, with one counter for each
  // of the two cycles in which a stir can show
  logic [5:0] stage4_stirs, stage5_stirs;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      stage4_stirs <= '0;
      stage5_stirs <= '0;
    end else if (!verdict_awaited) begin
      stage4_stirs <= '0;
      stage5_stirs <= '0;
    end else begin
      if (stir_history[3] && stage4_stirs != '1) begin
        stage4_stirs <= stage4_stirs + 6'd1;
      end
      if (stir_history[4] && stage5_stirs != '1) begin
        stage5_stirs <= stage5_stirs + 6'd1;
      end
    end
  end

  assert_pattern_reader_cross_inv_live_stir_shows: assert property (
      restarted_by_stir |-> stir_history[3] || stir_history[4]
  );

  assert_pattern_reader_cross_inv_live_stir_restarts: assert property (
      stir_restarts <= 7'(stage4_stirs) + 7'(stage5_stirs)
  );

  // Stirs since the wait began. The next helper adds those that are still in
  // flight.
  logic [5:0] stirs_in_wait;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) stirs_in_wait <= '0;
    else if (!verdict_awaited) stirs_in_wait <= '0;
    else if (verdict_stirred && stirs_in_wait != '1) begin
      stirs_in_wait <= stirs_in_wait + 6'd1;
    end
  end

  assert_pattern_reader_cross_inv_live_stage_counts: assert property (
      8'(stage4_stirs) + 8'(stir_history[1]) + 8'(stir_history[2]) +
          8'(stir_history[3]) <= 8'(stirs_in_wait) + 8'd3 &&
      8'(stage5_stirs) + 8'(stir_history[1]) + 8'(stir_history[2]) +
          8'(stir_history[3]) + 8'(stir_history[4]) <=
        8'(stirs_in_wait) + 8'd4
  );

  // Wait begins in the cycle in which the host sends its done. From then on
  // both counts include the same stirs, until the smaller one is full.
  assert_pattern_reader_cross_inv_live_wait_starts_open: assert property (
      verdict_awaited |->
          host_window_open && (window_done || stirs_in_wait == '0)
  );

  assert_pattern_reader_cross_inv_live_counts_beside: assert property (
      cycles_since_host_end == HOST_SEND_CYCLES && stirs_sampled == '1 ||
        8'(stirs_in_wait) <=
            8'(stirs_sampled) + 8'(cycles_since_host_end) + 8'd2
  );

  assert_pattern_reader_cross_inv_live_stirs_in_wait: assert property (
      verdict_awaited |->
          8'(stirs_in_wait) <=
          8'(stirs_sampled) + 8'(cycles_since_host_end) + 8'd2
  );

  // Counts hold their values for one cycle after the wait, and none of them
  // ever saturates
  assert_pattern_reader_cross_inv_live_stirs_bounded: assert property (
      stirs_in_wait <= 6'd40
  );

  // Start that the host has detected stays detected for the rest of the
  // window. done can arrive before the start of the last window is cleared, so
  // a wait may contain the fall of that one and the rise of its own.
  assert_pattern_reader_cross_inv_live_start_stays_seen: assert property (
      host_window_open && cycles_since_raise >= 7'd4 && host.stirred_REG_2 |->
          host.started
  );

  assert_pattern_reader_cross_inv_live_no_old_start: assert property (
      verdict_awaited && cycles_since_raise <= 7'd3 |-> !host.stirred_REG_2
  );

  assert_pattern_reader_cross_inv_live_one_start: assert property (
      verdict_awaited |->
          3'(start_restarts) + 3'(restarted_by_start) <= 3'd1 + 3'(host.started)
  );

  // Host does not request raw after its answer, so from then on the select
  // can only fall. Each change that the host detects was in flight when the
  // wait began, or is that fall, since the path to the host adds no changes.
  assert_pattern_reader_cross_inv_live_no_raw_after_answer: assert property (
      req_answered && !read_raw_q |-> !host.readRaw
  );

  assert_pattern_reader_cross_inv_live_raw_stays_down: assert property (
      req_answered && !device_reads_raw_q |-> !device_reads_raw
  );
  logic [2:0] select_changes_pending;
  assign select_changes_pending = 3'(device_reads_raw !=
      raw_sample1) + 3'(raw_sample1 != host.rawSync_REG) +
    3'(host.rawSync_REG != host.rawSync_REG_1) +
    3'(host.rawSync_REG_1 != host.rawSync) + 3'(restarted_by_select);

  assert_pattern_reader_cross_inv_live_select_changes: assert property (
      verdict_awaited |->
          select_restarts + 8'(select_changes_pending) + 8'(device_reads_raw) <=
          8'd6
  );

  assert_pattern_reader_cross_inv_live_select_bounded: assert property (
      select_restarts <= 8'd6
  );
  logic [8:0] all_restarts;
  assign all_restarts =
      9'(stir_restarts) + 9'(select_restarts) + 9'(start_restarts);

  // Host's count grows by one each cycle, unless one of these causes
  // restarts it, and the wait ends when it reaches FINAL_CYCLE. The product
  // uses shifts and additions, as in times_max_gap.
  logic [12:0] restart_cycles;
  always_comb begin
    restart_cycles = '0;
    for (int shift = 0; shift < 4; shift++) begin
      if ((((FINAL_CYCLE + 1) >> shift) & 1) == 1) begin
        restart_cycles = restart_cycles + (13'(all_restarts) << shift);
      end
    end
  end

  assert_pattern_reader_cross_inv_live_still_bounded: assert property (
      host.still <= 4'(FINAL_CYCLE)
  );

  // done takes two cycles to reach the count
  assert_pattern_reader_cross_inv_live_done_seen_soon: assert property (
      verdict_awaited && !host.doneSeen |-> cycles_awaited <= 13'd2
  );

  assert_pattern_reader_cross_inv_live_wait_bound: assert property (
      verdict_awaited |->
          cycles_awaited <= 13'd2 + 13'(host.still) + restart_cycles
  );

  assert_pattern_reader_cross_inv_live_waited_bound: assert property (
      cycles_awaited <= 13'd3 + 13'(host.still) + restart_cycles
  );

  assert_pattern_reader_cross_verdict_arrives: assert property (@(posedge clk)
    cycles_awaited < 13'(VERDICT_LIMIT_CYCLES));

  cover_pattern_reader_cross_verdict_long_wait: cover property (
      @(posedge clk) cycles_awaited == 13'd20
  );

  // Verdict changes after the host took its sample, and the host samples it
  // again
  cover_pattern_reader_cross_verdict_read_again: cover property (@(posedge clk)
    host.still > 4'(SAMPLE_CYCLE) && restarted_by_stir && is_current_window &&
        !host.verdictFinal);

  // Once final, the verdict holds, even if a reader on a parked clock starts
  // late
  assert_pattern_reader_cross_final_verdict_holds: assert property (
      @(posedge clk)
      verdict_final && verdict_final_q |->
        $stable({resp_valid_lane, resp_aggregate, resp_lanes})
  );

  // MainbandRxGate treats two rxAlive pulses after a switch of the source as
  // three rx_clk edges after the switch, and drops a pulse in the clock of a
  // switch. The count therefore starts at the clk edge at which a pulse begins
  // and ends at the edge that samples the next one.
  //
  // Host reads a clock as parked after 3 x SER_RATIO cycles without a
  // pulse.
  //
  // rx_edge_count changes only on rx_clk. Each clk edge adds the increase since
  // the last one, which
  // `assume_pattern_reader_cross_rx_edges_per_cycle_bounded` keeps below the
  // wrap.
  localparam int QUIET_LIMIT_CYCLES = 3 * SER_RATIO;
  logic alive_pulse_seen, pulse_period_slow;
  logic [2:0] edges_since_pulse;
  logic [6:0] edges_since_pulse_now;
  logic [$clog2(QUIET_LIMIT_CYCLES + 1)-1:0] cycles_without_pulse;
  logic [7:0] cycles_stood_still;
  logic parked_since_pulse;
  assign edges_since_pulse_now =
      7'(edges_since_pulse) + 7'(6'(rx_edge_count - rx_edge_count_q));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      alive_pulse_seen <= 1'b0;
      pulse_period_slow <= 1'b0;
      edges_since_pulse <= '0;
      cycles_without_pulse <= '0;
      cycles_stood_still <= '0;
      parked_since_pulse <= 1'b0;
    end else begin
      edges_since_pulse <= host.io_rxAlive ?
                     (6'(rx_edge_count - rx_edge_count_q) > 6'd7 ? 3'd7 :
                      3'(rx_edge_count - rx_edge_count_q)) :
                     edges_since_pulse_now > 7'd7 ?
                         3'd7 : edges_since_pulse_now[2:0];
      if (host.io_rxAlive) alive_pulse_seen <= 1'b1;

      // High if every tick since the last pulse followed the previous tick
      // after MAX_TICK_GAP_CYCLES
      if (host.io_rxAlive) pulse_period_slow <= rx_run && !clock_moves;
      else if (!rx_run || clock_moves ||
          rx_ticked && cycles_since_tick != 4'(MAX_TICK_GAP_CYCLES - 1)) begin
        pulse_period_slow <= 1'b0;
      end

      // Cycles without a pulse while the clock runs and its source does not
      // change
      cycles_without_pulse <= !rx_run || clock_moves || host.io_rxAlive ? '0 :
                   cycles_without_pulse == QUIET_LIMIT_CYCLES - 1 ?
                       cycles_without_pulse : cycles_without_pulse + 1'b1;
      cycles_stood_still <= rx_run ? '0 : cycles_stood_still == '1 ?
          cycles_stood_still : cycles_stood_still + 8'd1;
      if (cycles_stood_still >= 8'(LONG_PARK_CYCLES)) begin
        parked_since_pulse <= 1'b1;
      end else if (host.io_rxAlive) parked_since_pulse <= 1'b0;
    end
  end

  assert_pattern_reader_cross_alive_pulse_covers_three_edges: assert property (
      @(posedge clk)
      host.io_rxAlive && alive_pulse_seen |-> edges_since_pulse_now >= 7'd3
  );

  assert_pattern_reader_cross_alive_pulse_while_running: assert property (
      @(posedge clk)
      rx_run && !clock_moves |->
          cycles_without_pulse < QUIET_LIMIT_CYCLES - 1 || host.io_rxAlive
  );

  // Helpers for these two rules. The count of the edges is at least the age of
  // the echo, and the device outputs a flip only at an age of four. The time
  // without a pulse is at most one turn of the loop, as for the park flag.
  assert_pattern_reader_cross_inv_alive_pulse_age: assert property (
      host_echo != host_echo_q |->
          6'(rx_edge_count - rx_edge_count_q) >= 6'(echo_age) &&
        (!alive_pulse_seen || edges_since_pulse >= 3'd4)
  );

  assert_pattern_reader_cross_inv_alive_edges_since_echo: assert property (
      alive_pulse_seen && host_echo == host_echo_q |->
          edges_since_pulse_now >= 7'(echo_age)
  );

  assert_pattern_reader_cross_inv_alive_quiet_before_turn: assert property (
      rx_clk_running && echo_changes == '0 |->
          9'(cycles_without_pulse) <= 9'(cycles_since_restart) + 9'd1
  );

  assert_pattern_reader_cross_inv_alive_quiet_settled: assert property (
      rx_clk_running && echo_changes != '0 && device_alive == host_echo &&
          host_echo == host_echo_q |->
        9'(cycles_without_pulse) <= echo_pace_cycles
  );

  assert_pattern_reader_cross_inv_alive_quiet_in_flight: assert property (
      rx_clk_running && echo_changes != '0 && device_alive != host_echo &&
          host_echo == host_echo_q |->
        9'(cycles_without_pulse) <= 9'(LOOP_OUT_CYCLES) + 9'(alive_age)
  );

  cover_pattern_reader_cross_alive_pulse_after_park: cover property (
      @(posedge clk)
      parked_since_pulse && rx_run && host.io_rxAlive
  );

  cover_pattern_reader_cross_alive_pulse_slow_clk: cover property (
      @(posedge clk)
      host.io_rxAlive && alive_pulse_seen && pulse_period_slow
  );

  // Rules that every requester assumes of the host
  pattern_reader_host_props #(.HOST_IS_DUT(1'b1), .N_LANES(N_LANES)) u_host (
    .clk, .rst, .ltsm_in_reset, .req_valid, .req_ready, .done, .resp_valid,
    .resp_ready, .resp_lanes, .resp_aggregate, .resp_valid_lane,
    .verdict_final);

  ////////////
  // Covers //
  ////////////
  // A verdict becomes final after the reader has finished
  cover_pattern_reader_cross_final_after_reader: cover property (@(posedge clk)
    verdict_final && resp_valid && is_current_window && !reader_window &&
        rx_verdict != '0);

  // Reader's window closes some edges after the local done
  cover_pattern_reader_cross_window_closes_on_done: cover property (
      @(posedge rx_clk)
      reader_window && !reader_window_next && is_current_window &&
          edges_open_after_end >= 4'd1
  );

  // Run that compared words passes a Lane when the verdict becomes final
  cover_pattern_reader_cross_passing_lane_at_final: cover property (
      @(posedge clk)
      verdict_rose && is_current_window && reader_saw_word && resp_lanes != '0
  );

  // The host reports a fail for a run that compared no word, for example when
  // the clock parks at the same time
  cover_pattern_reader_cross_no_word_fails: cover property (@(posedge clk)
    verdict_rose && is_current_window && failed_without_word &&
        rx_verdict != '0);

  // rx_clk restarts after a park that was long enough for the host to read it
  // as parked, and the first edge of that burst brings the first word of a
  // window
  cover_pattern_reader_cross_restart_after_long_park: cover property (
      @(posedge clk)
      rx_restarted && cycles_parked >= LONG_PARK_CYCLES
  );

  cover_pattern_reader_cross_word_after_long_park: cover property (
      @(posedge rx_clk)
      rx_start && rx_word && host_window_open && device_reads_raw &&
          cycles_parked >= LONG_PARK_CYCLES
  );

  // Parked rx_clk runs again, and the park flag clears
  cover_pattern_reader_cross_park_clears: cover property (@(posedge clk)
    host.rxParked ##[1:$] !host.rxParked);

  // Verdict becomes final through the park timeout
  cover_pattern_reader_cross_final_through_park_timeout: cover property (
      @(posedge clk)
      verdict_final && resp_valid && is_current_window && reader_window &&
          rx_lanes[3]
  );

  // Window the reader never started
  cover_pattern_reader_cross_reader_never_started: cover property (
      @(posedge clk)
      verdict_final && resp_valid && !is_current_window
  );

  // Spec allows a done before the first word, a done within a run with
  // words after it, and a done while the clock is parked
  cover_pattern_reader_cross_done_before_first_word: cover property (
      @(posedge clk)
      req_answered && done && !window_done && is_current_window &&
          !reader_saw_word && rx_run
  );

  cover_pattern_reader_cross_word_after_done: cover property (@(posedge rx_clk)
    window_armed && window_done && reader_window_number == request_number &&
        reader_window && rx_word);

  cover_pattern_reader_cross_done_while_parked: cover property (@(posedge clk)
    req_answered && done && !window_done && is_current_window &&
        reader_saw_word && !rx_run);

  // rx_clk restarts after done, with the next burst
  cover_pattern_reader_cross_restart_after_done: cover property (@(posedge clk)
    window_armed && window_done && rx_restarted);

  // Burst of a single edge in a window
  cover_pattern_reader_cross_single_edge_burst: cover property (@(posedge clk)
    window_armed && rx_run_q && !rx_run &&
        ticks_since_restart + 5'(rx_ticked) == 5'd1);

  // With a free running clock, rx_clk does not park from the request to the
  // final verdict
  cover_pattern_reader_cross_free_running_clk_passes: cover property (
      @(posedge clk)
      verdict_rose && is_current_window && reader_saw_word && !parked_in_window &&
          rx_lanes[3]
  );

  // With bursts, rx_clk parks within a window and runs again before the final
  // verdict
  cover_pattern_reader_cross_park_inside_window_passes: cover property (
      @(posedge clk)
      verdict_rose && is_current_window && reader_saw_word && parked_in_window &&
          rx_run && rx_lanes[3]
  );

  // The two ways to an answer, and an answer after at least 3 x SER_RATIO
  // cycles
  cover_pattern_reader_cross_ready_once_served: cover property (@(posedge clk)
    req_accepted && rx_run && !device_reads_raw && is_current_window);

  cover_pattern_reader_cross_ready_once_parked: cover property (@(posedge clk)
    req_accepted && device_reads_raw && !is_current_window);

  cover_pattern_reader_cross_ready_late: cover property (@(posedge clk)
    req_accepted && cycles_since_raise >= 8'(3 * SER_RATIO));

  // Select rises and falls within one window, and that window passes
  logic [1:0] select_turned;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) select_turned <= '0;
    else if (req_raised) begin
      select_turned <= '0;
    end else begin
      if (device_reads_raw && !device_reads_raw_q) select_turned[0] <= 1'b1;
      if (select_turned[0] && !device_reads_raw) select_turned[1] <= 1'b1;
    end
  end

  cover_pattern_reader_cross_select_up_and_down_in_window: cover property (
      @(posedge clk)
      verdict_rose && is_current_window && reader_saw_word && select_turned[1] &&
          resp_lanes != '0
  );

  // Window ends unserved while the host still requests raw, and the next one
  // passes
  logic window_left_raw;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) window_left_raw <= 1'b0;
    else if (host_window_open && !host_window_open_next && !is_current_window) begin
      window_left_raw <= host.readRaw;
    end else if (host_window_open && !host_window_open_next) begin
      window_left_raw <= 1'b0;
    end
  end

  cover_pattern_reader_cross_unserved_window_left_raw: cover property (
      @(posedge clk)
      host_window_open && !host_window_open_next && !is_current_window &&
          host.readRaw && host.lastUnserved
  );

  cover_pattern_reader_cross_passes_after_left_raw: cover property (
      @(posedge clk)
      verdict_rose && is_current_window && reader_saw_word && window_left_raw &&
          resp_lanes != '0
  );

  // Request is raised on a parked clock that has cleared all but one flop of
  // the chain, and it is dropped before its arming flips. The select still
  // falls later.
  logic one_flop_left, dropped_with_flop_left;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      one_flop_left <= 1'b0;
      dropped_with_flop_left <= 1'b0;
    end else if (req_raised) begin
      one_flop_left <= device_reads_raw && !device.raw_REG_1;
      dropped_with_flop_left <= 1'b0;
    end else if (one_flop_left && req_dropped &&
        cycles_since_raise <= 8'd1) begin
      dropped_with_flop_left <= 1'b1;
    end
  end

  cover_pattern_reader_cross_select_falls_after_drop: cover property (
      @(posedge clk)
      dropped_with_flop_left && device_reads_raw_q && !device_reads_raw
  );

  // rx_clk stops after one to four edges have sampled the arming, and that
  // window still passes
  logic [2:0] stopped_at_arm_age;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) stopped_at_arm_age <= '0;
    else if (req_raised) stopped_at_arm_age <= '0;
    else if (rx_stops && awaiting_ready && cycles_since_raise >= 8'd2 &&
        arm_age <= 3'd4) begin
      stopped_at_arm_age <= arm_age;
    end
  end
  for (genvar i = 1; i <= 4; i++) begin : g_stop_at
    cover_pattern_reader_cross_passes_after_early_stop: cover property (
        @(posedge clk)
        verdict_rose && is_current_window && reader_saw_word &&
            stopped_at_arm_age == 3'(i) && resp_lanes != '0
    );
  end

  cover_pattern_reader_cross_stop_before_request: cover property (@(posedge clk)
    req_raised && !rx_stops && cycles_since_stop < 7'd8 &&
        request_number != 3'd0);

  cover_pattern_reader_cross_stop_after_answer: cover property (@(posedge clk)
    req_answered && rx_stops && cycles_since_accept <= 8'd8);

  // Request is dropped before the arming flips, as it flips, with the clock
  // running, with it stopped, and in the cycle of its answer. The window after
  // it still passes.
  logic [4:0] drop_case, dropped_cases;
  assign drop_case = {req_dropped && req_ready, req_dropped && !rx_run &&
      !req_ready,
                    req_dropped && rx_run && cycles_since_raise > 8'd2 &&
                        !req_ready,
                    req_dropped && cycles_since_raise == 8'd1, req_dropped &&
                        cycles_since_raise == '0};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) dropped_cases <= '0;
    else if (req_dropped) dropped_cases <= drop_case;
    else if (req_answered && !host_window_open) dropped_cases <= '0;
  end
  for (genvar i = 0; i < 5; i++) begin : g_drop_at
    cover_pattern_reader_cross_passes_after_dropped_request: cover property (
        @(posedge clk)
        verdict_rose && is_current_window && reader_saw_word &&
            dropped_cases[i] && resp_lanes != '0
    );
  end

  // Next window is armed while rx_clk still runs
  cover_pattern_reader_cross_armed_on_running_clk: cover property (
      @(posedge clk)
      req_raised && rx_run && request_number != 3'd0
  );

  // Two bad samples in a row, in a window that still passes
  logic two_bad_samples, bad_sample_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      two_bad_samples <= 1'b0;
      bad_sample_q <= 1'b0;
    end else begin
      bad_sample_q <= verdict_glitch && done_recorded;
      two_bad_samples <= !req_raised && (two_bad_samples ||
          bad_sample_q && verdict_glitch && done_recorded);
    end
  end

  cover_pattern_reader_cross_two_bad_samples: cover property (@(posedge clk)
    verdict_rose && is_current_window && two_bad_samples && resp_lanes != '0);

  // Valid fails while every data Lane passes
  cover_pattern_reader_cross_valid_fails_lanes_pass: cover property (
      @(posedge clk)
      verdict_rose && is_current_window && !resp_valid_lane && resp_lanes == '1
  );

  // Second window completes
  cover_pattern_reader_cross_second_window: cover property (@(posedge clk)
    verdict_final && resp_valid && is_current_window && request_number == 3'd2);

endmodule

bind PatternReaderCrossView pattern_reader_cross_fv u_fv (.*);
