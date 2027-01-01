// Guarantees of MBInitSM to the LTSM. mbinit asserts them. link_training_sm,
// which does not include MBInitSM, assumes them.

module mbinit_to_ltsm_props #(
  parameter bit MBINIT_IS_DUT = 1'b1,
  parameter int NEGOTIATED_WIDTH = 16
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,
  input logic error,
  input logic step,
  input logic stall,
  input logic substate_paused,
  input logic width_valid,
  input logic [2:0] state,
  input logic interop_fail,
  input logic reversal,
  input logic negotiated,
  input logic [NEGOTIATED_WIDTH-1:0] neg_bits,
  input logic adv_phase,

  // x8 mode that PARAM negotiated and the codes that an apply writes
  input logic x8_negotiated,
  input logic [2:0] tx_code,
  input logic [2:0] rx_code,

  // Tx point test requester's start and done, and the responder's start
  input logic d2c_requester_start,
  input logic d2c_requester_done,
  input logic d2c_responder_start,

  // Pattern its responder expects
  input logic [1:0] d2c_responder_pattern,

  // Module's own use of the pattern writer and reader
  input logic using_writer,
  input logic using_reader,

  // Its pattern writer request was accepted, and the requested pattern
  input logic pw_req_accepted,
  input logic [1:0] pw_pattern_type,

  // Its burst is open, from that request to the writer's complete
  input logic writer_pending,

  // Advertised rate and the negotiated rate
  input logic [3:0] loc_rate,
  input logic [3:0] negotiated_rate,

  // Sideband packet offered to both halves, and each half's claim
  input logic sideband_rx_valid,
  input logic [127:0] sideband_rx_data,
  input logic req_rx_ready,
  input logic rsp_rx_ready,

  // Local clock requested on the receiver, unless bypassed, and whether the
  // PHY has switched to the requested clock. Also its pattern reader request,
  // whether that request was accepted, and whether its reader is open.
  input logic clk_bypass,
  input logic clk_req,
  input logic clk_settled,
  input logic pr_window_req,
  input logic pr_window_accepted,
  input logic pr_window_open
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Set once a run has started
  logic start_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) start_seen <= 1'b0;
    else if (start) start_seen <= 1'b1;
  end

  // Idle until its first start. It does not stop when start drops, so after a
  // run is cut short it may still act until reset.
  property p_no_activity_before_start;
    !(start_seen || start) |->
      !step && !stall && !substate_paused && !width_valid && !done && !error &&
      !interop_fail && !negotiated && !d2c_requester_start &&
          !d2c_responder_start &&
      !using_writer && !using_reader;
  endproperty

  // done comes only at the end of REPAIRMB, and done and the negotiated values
  // are stable until reset
  property p_done_only_in_repairmb_and_held;
    (done |-> state >= 3'd5) and ($past(done) |-> done);
  endproperty

  // Lane reversal is requested only in REVERSALMB, once per training
  property p_reversal_only_in_reversalmb_and_held;
    ($rose(reversal) |-> state == 3'd4) and ($past(reversal) |-> reversal);
  endproperty
  property p_results_stable_after_done;
    $past(done) |->
      $stable({state, reversal, interop_fail, negotiated, neg_bits,
               adv_phase});
  endproperty

  // Run is done only after PARAM, and PARAM negotiates once, so its results
  // are stable for the rest of the run
  property p_done_after_negotiation;
    done |-> negotiated;
  endproperty
  property p_negotiated_settings_stable;
    (start || done) && $past(start && negotiated) |->
      negotiated && $stable(neg_bits) && $stable(x8_negotiated);
  endproperty

  // PARAM runs once per reset, so the x8 mode is stable even after the LTSM has
  // stopped the run, while the reader may still decode with it
  property p_x8_mode_stable_after_negotiation;
    $past(negotiated) |-> negotiated && $stable(x8_negotiated);
  endproperty

  // At `done` no engine is started and no requester test is open, so nothing of
  // MBINIT remains on the sideband. A requester's test runs from the cycle
  // after its start to its done.
  logic requester_test_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) requester_test_active <= 1'b0;
    else if (requester_test_active) begin
      requester_test_active <= !d2c_requester_done;
    end else if (d2c_requester_start) requester_test_active <= 1'b1;
  end
  property p_no_engine_started_at_done;
    done |->
        !d2c_requester_start && !requester_test_active && !d2c_responder_start;
  endproperty

  // Its responder runs only in the Lane repair tests, with Per Lane ID
  property p_responder_expects_per_lane_id;
    d2c_responder_start |-> d2c_responder_pattern == 2'd2;
  endproperty

  // It uses the pattern and D2C engines only after PARAM, as REPAIRCLK is the
  // first substate to send a pattern. By then the x8 mode that the reader
  // decodes with is stable.
  property p_negotiated_before_pattern_use;
    using_writer || using_reader || d2c_requester_start ||
        d2c_responder_start |->
      $past(negotiated);
  endproperty

  // REPAIRCLK comes before every other pattern, so clock repair never follows a
  // burst with Valid, whose postamble would still be pending
  logic pw_valid_sent;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) pw_valid_sent <= 1'b0;
    else if (pw_req_accepted && pw_pattern_type != 2'd0) pw_valid_sent <= 1'b1;
  end
  property p_clock_repair_before_valid_patterns;
    pw_req_accepted && pw_pattern_type == 2'd0 |-> !pw_valid_sent;
  endproperty

  // REPAIRVAL sends a pattern with Valid in every run, so it is done only after
  // the writer accepted one
  property p_done_after_valid_pattern;
    done |-> pw_valid_sent;
  endproperty

  // It applies no width while the pattern reader may have a window open for it,
  // in its own test or in the remote's test on the responder, as the reader
  // decodes the lanes with that width
  property p_width_written_only_with_reader_idle;
    width_valid |-> !using_reader && !d2c_responder_start;
  endproperty

  // Nor does it apply one or request a reversal while a burst is open or its
  // test runs, as the burst's words are sent on those Lanes
  property p_lane_map_written_only_while_quiet;
    width_valid || reversal && !$past(reversal) |->
      !pw_req_accepted && !writer_pending && !d2c_requester_start && !requester_test_active;
  endproperty

  // It applies a width only in REPAIRMB
  property p_width_written_only_in_repairmb;
    width_valid |-> state == 3'd5;
  endproperty

  // It uses the pattern writer and reader itself only before its first engine
  // start, in REPAIRCLK, REPAIRVAL and REVERSALMB, and not after done
  logic engine_test_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) engine_test_seen <= 1'b0;
    else if (d2c_requester_start || d2c_responder_start) begin
      engine_test_seen <= 1'b1;
    end
  end
  property p_own_pattern_use_before_engine_tests;
    using_writer || using_reader |->
      !engine_test_seen && !d2c_requester_start && !d2c_responder_start &&
          !done;
  endproperty

  // The LTSM resets it asynchronously, so it releases both immediately in reset
  property p_pattern_engines_released_in_reset;
    disable iff (1'b0) rst |-> !using_writer && !using_reader;
  endproperty

  // `done` and an error are never high together, and in a run an error is never
  // raised while paused
  property p_no_error_with_done;
    done |-> !error;
  endproperty
  property p_no_error_while_paused;
    start && error |-> !substate_paused;
  endproperty

  // Without interoperable settings a run fails
  property p_interop_failure_reports_error;
    interop_fail && start |-> error;
  endproperty

  // Apply in a run writes a width of the package after PARAM, or 000b when
  // no degrade is possible. The Lane maps accept no other code.
  function automatic logic is_package_lane_map(logic [2:0] lane_map_code);
    return x8_negotiated ? lane_map_code inside {3'b011, 3'b100, 3'b101}
               : lane_map_code inside {3'b001, 3'b010, 3'b011};
  endfunction
  property p_width_code_defined;
    start && width_valid |-> negotiated &&
      (is_package_lane_map(tx_code) || tx_code == '0) &&
      (is_package_lane_map(rx_code) || rx_code == '0);
  endproperty

  // 000b width is never handed over, as it fails the run in REPAIRMB, and
  // nothing more is applied after done
  logic unusable_width_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) unusable_width_seen <= 1'b0;
    else if (start && width_valid && (tx_code == '0 || rx_code == '0)) begin
      unusable_width_seen <= 1'b1;
    end
  end
  property p_no_handover_without_usable_width;
    (done |-> !unusable_width_seen && !width_valid) and
    (state != 3'd5 |-> !unusable_width_seen);
  endproperty

  // Last apply gives both Lane maps the same width, which LogicalPhy checks
  // in Active. REPAIRMB applies at least once in every run that ends with done.
  // A run that the LTSM stopped is not checked, since the LTSM has gone to
  // TRAINERROR.
  function automatic logic [4:0] lane_count(logic [2:0] lane_map_code);
    case (lane_map_code)
      3'b011: return x8_negotiated ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction
  logic width_written, run_cut_short;
  logic [2:0] last_tx_lane_map, last_rx_lane_map;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      width_written <= 1'b0;
      run_cut_short <= 1'b0;
      last_tx_lane_map <= '0;
      last_rx_lane_map <= '0;
    end else begin
      if (start_seen && !start && !done) run_cut_short <= 1'b1;
      if (width_valid) begin
        width_written <= 1'b1;
        last_tx_lane_map <= tx_code;
        last_rx_lane_map <= rx_code;
      end
    end
  end
  property p_equal_widths_at_done;
    done && !run_cut_short |->
        width_written &&
        lane_count(last_tx_lane_map) == lane_count(last_rx_lane_map);
  endproperty

  // It claims only an offered packet that is an MBINIT message, in one half
  // only, so no other LTSM client receives the same packet
  property p_accepts_only_mbinit_messages;
    req_rx_ready || rsp_rx_ready |->
      sideband_rx_valid && sideband_rx_data[21:14] inside {8'hA5, 8'hAA} &&
      !(req_rx_ready && rsp_rx_ready);
  endproperty

  // Common rate does not exceed the local rate
  property p_negotiated_rate_within_local_rate;
    negotiated |-> negotiated_rate <= loc_rate;
  endproperty

  // LTSM restarts its 8 ms timer on each step or Stall, so a step must
  // accompany every substate transition, within one cycle. Then each substate
  // times out on its own.
  logic [2:0] state_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) state_q <= '0;
    else state_q <= state;
  end
  logic state_changed;
  assign state_changed = state != state_q;
  property p_step_with_state_change;
    start && step |-> ##[0:1] state_changed;
  endproperty
  property p_state_change_with_step;
    start && state_changed |-> step || $past(step);
  endproperty

  // Local SFES is off, so there is no SBFE exchange and PARAM never stalls
  property p_no_stall;
    !stall;
  endproperty

  // Substate stays at PARAM until started, and steps through MBINIT in
  // order (state_q above)
  property p_state_is_param_before_start;
    !start_seen |-> state == '0;
  endproperty
  property p_state_order;
    state == state_q || state_q < 3'd6 && state == state_q + 3'd1;
  endproperty

  // REPAIRCLK samples the remote's clock with the local one, which only that
  // substate requests. A reader starts there and in REPAIRVAL only on the
  // requested clock, and not in the first cycle, when the LTSM still drives the
  // previous substate's request to the PHY. No reader is open across the
  // switch.
  property p_local_clock_req_in_repairclk;
    clk_req == (!clk_bypass && state == 3'd2);
  endproperty
  property p_reader_waits_for_clock;
    pr_window_req && state inside {3'd2, 3'd3} |->
        clk_settled && !state_changed;
  endproperty
  property p_reader_closed_at_clock_switch;
    state_changed && (state == 3'd2 || state_q == 3'd2) |->
        !pr_window_open && !pr_window_accepted;
  endproperty

  // REPAIRVAL ends only after its own reader has run, with the PHY back on the
  // remote's clock
  logic valid_window_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) valid_window_seen <= 1'b0;
    else if (pr_window_accepted && state == 3'd3) valid_window_seen <= 1'b1;
  end
  property p_remote_clock_before_repairval_exit;
    state_changed && state_q == 3'd3 |-> valid_window_seen;
  endproperty

  // Point test runs only in REPAIRMB
  property p_d2c_tests_only_in_repairmb;
    d2c_requester_start || d2c_responder_start |-> state == 3'd5;
  endproperty

  // Substate is always a defined one, PARAM to REPAIRMB
  property p_state_code_defined;
    disable iff (1'b0) state <= 3'd6;
  endproperty

  // Its reset is asynchronous, so while reset is held it reports nothing
  property p_outputs_low_in_reset;
    disable iff (1'b0) rst |->
      state == '0 && !done && !error && !step && !stall && !substate_paused &&
      !interop_fail && !reversal && !width_valid && !negotiated &&
      !d2c_requester_start && !d2c_responder_start;
  endproperty

  if (MBINIT_IS_DUT) begin : g_mbinit
    assert_mbinit_to_ltsm_state_code_defined: assert property (
        p_state_code_defined
    );

    assert_mbinit_to_ltsm_outputs_low_in_reset: assert property (
        p_outputs_low_in_reset
    );

    assert_mbinit_to_ltsm_state_is_param_before_start: assert property (
        p_state_is_param_before_start
    );

    assert_mbinit_to_ltsm_state_order: assert property (p_state_order);

    assert_mbinit_to_ltsm_done_only_in_repairmb_and_held: assert property (
        p_done_only_in_repairmb_and_held
    );

    assert_mbinit_to_ltsm_no_activity_before_start: assert property (
        p_no_activity_before_start
    );

    assert_mbinit_to_ltsm_results_stable_after_done: assert property (
        p_results_stable_after_done
    );

    assert_mbinit_to_ltsm_reversal_only_in_reversalmb_and_held: assert property
        (
            p_reversal_only_in_reversalmb_and_held
        );

    assert_mbinit_to_ltsm_negotiated_settings_stable: assert property (
        p_negotiated_settings_stable
    );

    assert_mbinit_to_ltsm_done_after_negotiation: assert property (
        p_done_after_negotiation
    );

    assert_mbinit_to_ltsm_no_engine_started_at_done: assert property (
        p_no_engine_started_at_done
    );

    assert_mbinit_to_ltsm_responder_expects_per_lane_id: assert property (
        p_responder_expects_per_lane_id
    );

    assert_mbinit_to_ltsm_own_pattern_use_before_engine_tests: assert property (
        p_own_pattern_use_before_engine_tests
    );

    assert_mbinit_to_ltsm_pattern_engines_released_in_reset: assert property (
        p_pattern_engines_released_in_reset
    );

    assert_mbinit_to_ltsm_width_written_only_with_reader_idle: assert property (
        p_width_written_only_with_reader_idle
    );

    assert_mbinit_to_ltsm_lane_map_written_only_while_quiet: assert property
        (
            p_lane_map_written_only_while_quiet
        );

    assert_mbinit_to_ltsm_width_written_only_in_repairmb: assert property (
        p_width_written_only_in_repairmb
    );

    assert_mbinit_to_ltsm_negotiated_before_pattern_use: assert property (
        p_negotiated_before_pattern_use
    );

    assert_mbinit_to_ltsm_x8_mode_stable_after_negotiation: assert property (
        p_x8_mode_stable_after_negotiation
    );

    assert_mbinit_to_ltsm_done_after_valid_pattern: assert property (
        p_done_after_valid_pattern
    );

    assert_mbinit_to_ltsm_clock_repair_before_valid_patterns: assert property (
        p_clock_repair_before_valid_patterns
    );

    assert_mbinit_to_ltsm_no_error_with_done: assert property (
        p_no_error_with_done
    );

    assert_mbinit_to_ltsm_no_error_while_paused: assert property (
        p_no_error_while_paused
    );

    assert_mbinit_to_ltsm_interop_failure_reports_error: assert property (
        p_interop_failure_reports_error
    );

    assert_mbinit_to_ltsm_width_code_defined: assert property (
        p_width_code_defined
    );

    assert_mbinit_to_ltsm_no_handover_without_usable_width: assert property (
        p_no_handover_without_usable_width
    );

    assert_mbinit_to_ltsm_negotiated_rate_within_local_rate: assert property (
        p_negotiated_rate_within_local_rate
    );

    assert_mbinit_to_ltsm_step_with_state_change: assert property (
        p_step_with_state_change
    );

    assert_mbinit_to_ltsm_state_change_with_step: assert property (
        p_state_change_with_step
    );

    assert_mbinit_to_ltsm_no_stall: assert property (p_no_stall);

    assert_mbinit_to_ltsm_equal_widths_at_done: assert property (
        p_equal_widths_at_done
    );

    assert_mbinit_to_ltsm_accepts_only_mbinit_messages: assert property (
        p_accepts_only_mbinit_messages
    );

    assert_mbinit_to_ltsm_local_clock_req_in_repairclk: assert property (
        p_local_clock_req_in_repairclk
    );

    assert_mbinit_to_ltsm_reader_waits_for_clock: assert property (
        p_reader_waits_for_clock
    );

    assert_mbinit_to_ltsm_reader_closed_at_clock_switch: assert property (
        p_reader_closed_at_clock_switch
    );

    assert_mbinit_to_ltsm_remote_clock_before_repairval_exit: assert property (
        p_remote_clock_before_repairval_exit
    );

    assert_mbinit_to_ltsm_d2c_tests_only_in_repairmb: assert property (
        p_d2c_tests_only_in_repairmb
    );

    cover_mbinit_to_ltsm_two_steps: cover property (
        start && step ##1 start && step [->1]
    );
  end else begin : g_ltsm
    assume_mbinit_to_ltsm_state_code_defined: assume property (
        p_state_code_defined
    );

    assume_mbinit_to_ltsm_outputs_low_in_reset: assume property (
        p_outputs_low_in_reset
    );

    assume_mbinit_to_ltsm_state_is_param_before_start: assume property (
        p_state_is_param_before_start
    );

    assume_mbinit_to_ltsm_state_order: assume property (p_state_order);

    assume_mbinit_to_ltsm_done_only_in_repairmb_and_held: assume property (
        p_done_only_in_repairmb_and_held
    );

    assume_mbinit_to_ltsm_no_activity_before_start: assume property (
        p_no_activity_before_start
    );

    assume_mbinit_to_ltsm_results_stable_after_done: assume property (
        p_results_stable_after_done
    );

    assume_mbinit_to_ltsm_reversal_only_in_reversalmb_and_held: assume property
        (
            p_reversal_only_in_reversalmb_and_held
        );

    assume_mbinit_to_ltsm_negotiated_settings_stable: assume property (
        p_negotiated_settings_stable
    );

    assume_mbinit_to_ltsm_done_after_negotiation: assume property (
        p_done_after_negotiation
    );

    assume_mbinit_to_ltsm_no_engine_started_at_done: assume property (
        p_no_engine_started_at_done
    );

    assume_mbinit_to_ltsm_responder_expects_per_lane_id: assume property (
        p_responder_expects_per_lane_id
    );

    assume_mbinit_to_ltsm_own_pattern_use_before_engine_tests: assume property (
        p_own_pattern_use_before_engine_tests
    );

    assume_mbinit_to_ltsm_pattern_engines_released_in_reset: assume property (
        p_pattern_engines_released_in_reset
    );

    assume_mbinit_to_ltsm_width_written_only_with_reader_idle: assume property (
        p_width_written_only_with_reader_idle
    );

    assume_mbinit_to_ltsm_lane_map_written_only_while_quiet: assume property
        (
            p_lane_map_written_only_while_quiet
        );

    assume_mbinit_to_ltsm_width_written_only_in_repairmb: assume property (
        p_width_written_only_in_repairmb
    );

    assume_mbinit_to_ltsm_negotiated_before_pattern_use: assume property (
        p_negotiated_before_pattern_use
    );

    assume_mbinit_to_ltsm_x8_mode_stable_after_negotiation: assume property (
        p_x8_mode_stable_after_negotiation
    );

    assume_mbinit_to_ltsm_done_after_valid_pattern: assume property (
        p_done_after_valid_pattern
    );

    assume_mbinit_to_ltsm_clock_repair_before_valid_patterns: assume property (
        p_clock_repair_before_valid_patterns
    );

    assume_mbinit_to_ltsm_no_error_with_done: assume property (
        p_no_error_with_done
    );

    assume_mbinit_to_ltsm_no_error_while_paused: assume property (
        p_no_error_while_paused
    );

    assume_mbinit_to_ltsm_interop_failure_reports_error: assume property (
        p_interop_failure_reports_error
    );

    assume_mbinit_to_ltsm_width_code_defined: assume property (
        p_width_code_defined
    );

    assume_mbinit_to_ltsm_no_handover_without_usable_width: assume property (
        p_no_handover_without_usable_width
    );

    assume_mbinit_to_ltsm_negotiated_rate_within_local_rate: assume property (
        p_negotiated_rate_within_local_rate
    );

    assume_mbinit_to_ltsm_step_with_state_change: assume property (
        p_step_with_state_change
    );

    assume_mbinit_to_ltsm_state_change_with_step: assume property (
        p_state_change_with_step
    );

    assume_mbinit_to_ltsm_no_stall: assume property (p_no_stall);

    assume_mbinit_to_ltsm_equal_widths_at_done: assume property (
        p_equal_widths_at_done
    );

    assume_mbinit_to_ltsm_accepts_only_mbinit_messages: assume property (
        p_accepts_only_mbinit_messages
    );

    assume_mbinit_to_ltsm_local_clock_req_in_repairclk: assume property (
        p_local_clock_req_in_repairclk
    );

    assume_mbinit_to_ltsm_reader_waits_for_clock: assume property (
        p_reader_waits_for_clock
    );

    assume_mbinit_to_ltsm_reader_closed_at_clock_switch: assume property (
        p_reader_closed_at_clock_switch
    );

    assume_mbinit_to_ltsm_remote_clock_before_repairval_exit: assume property (
        p_remote_clock_before_repairval_exit
    );

    assume_mbinit_to_ltsm_d2c_tests_only_in_repairmb: assume property (
        p_d2c_tests_only_in_repairmb
    );
  end

endmodule
