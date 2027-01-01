// Guarantees of MBTrainSM to the LTSM. mbtrain asserts them. link_training_sm,
// which does not include MBTrainSM, assumes them.

module mbtrain_to_ltsm_props #(
  parameter bit MBTRAIN_IS_DUT = 1'b1,
  parameter int MIN_MBTRAIN_CYCLES = 48
) (
  input logic clk,
  input logic rst,
  input logic in_mbtrain,
  input logic start,

  // LTSM is still training. It may abandon training for reasons that the
  // module cannot observe, such as a tuner failure or the remote's TRAINERROR.
  input logic live,
  input logic done,
  input logic goto_valid,
  input logic [1:0] goto,
  input logic step,
  input logic stall,
  input logic substate_paused,
  input logic freq_valid,
  input logic [3:0] freq,

  // PHY has locked to the last accepted rate
  input logic pll_lock,
  input logic [3:0] max_rate,
  input logic clear_retrain,

  // Module has tried what the Runtime Link Test requested
  input logic clear_busy,
  input logic tx_width_valid,
  input logic rx_width_valid,
  input logic error,
  input logic [3:0] state,
  input logic phy_in_retrain,

  // Forwarded clock and Track requested in the remote's RXCLKCAL
  input logic fwclk,
  input logic trk,

  // Request to hold the clock pair low, the widths that the module reads
  // and writes, and whether the package is x8
  input logic [2:0] local_lanes,
  input logic [2:0] remote_lanes,
  input logic [2:0] new_local_map,
  input logic [2:0] new_remote_map,
  input logic x8_negotiated,

  // Starts and dones of the four D2C requesters (Tx point, Tx eye, Rx point, Rx
  // eye), then the starts of the four responders
  input logic [3:0] req_start,
  input logic [3:0] req_done,
  input logic [3:0] responder_start,

  // Pattern each responder expects
  input logic [3:0][1:0] responder_pattern,

  // Sideband packet offered to both halves, and each half's claim
  input logic sideband_rx_valid,
  input logic [127:0] sideband_rx_data,
  input logic req_rx_ready,
  input logic rsp_rx_ready
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [3:0] SPEEDIDLE = 4'd2, RXCLKCAL = 4'd4,
    TO_PHYRETRAIN = 4'd13, TO_LINKINIT = 4'd14, LINKSPEED_S = 4'd11;

  // Once the LTSM stops MBTRAIN on a timeout or error, it ignores the module
  // until RESET. It reads widths only in MBTRAIN, and reads the handover in the
  // cycle before its TRAINERROR request, so the handover must be stable until
  // then.
  logic abandoned_q, in_mbtrain_q, training_abandoned, abandoned;
  logic [3:0] previous_state;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      abandoned_q <= 1'b0;
      in_mbtrain_q <= 1'b0;
      previous_state <= '0;
    end else begin
      if (training_abandoned || in_mbtrain && error) abandoned_q <= 1'b1;
      in_mbtrain_q <= in_mbtrain;
      previous_state <= state;
    end
  end
  assign training_abandoned = in_mbtrain && (!start && !done || !live) ||
    in_mbtrain_q && !in_mbtrain &&
        !(previous_state inside {TO_PHYRETRAIN, TO_LINKINIT});
  assign abandoned = abandoned_q || training_abandoned;

  function automatic logic is_package_lane_map(logic [2:0] lane_map_code);
    return x8_negotiated ? lane_map_code inside {3'b011, 3'b100, 3'b101}
               : lane_map_code inside {3'b001, 3'b010, 3'b011};
  endfunction

  // Cycles since MBTRAIN was last entered, saturating, and 0 on the entry
  // cycle itself
  logic [5:0] cycles_in_mbtrain_q, cycles_in_mbtrain;
  assign cycles_in_mbtrain = in_mbtrain &&
      !in_mbtrain_q ? '0 : cycles_in_mbtrain_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_in_mbtrain_q <= '0;
    else if (cycles_in_mbtrain != '1) begin
      cycles_in_mbtrain_q <= cycles_in_mbtrain + 6'd1;
    end else begin
      cycles_in_mbtrain_q <= cycles_in_mbtrain;
    end
  end

  // `done` signals the handover and is held until PHYRETRAIN sends the module
  // back
  property p_done_only_at_handover_and_held;
    (done |-> state inside {TO_PHYRETRAIN, TO_LINKINIT}) and
    ($past(done) && !$past(goto_valid) |-> done);
  endproperty

  // It steps and stalls only while started. The LTSM reads both only in
  // MBTRAIN.
  property p_step_only_while_started;
    disable iff (rst || abandoned) in_mbtrain && (step || stall) |-> start;
  endproperty

  // Outside MBTRAIN, while the LTSM still observes it, it does not pause,
  // change rate or width, clear PHY_IN_RETRAIN or request the clock or Track
  property p_no_activity_outside_mbtrain;
    disable iff (rst || abandoned) !in_mbtrain |->
      !substate_paused && !freq_valid && !clear_retrain && !tx_width_valid &&
          !rx_width_valid &&
      !fwclk && !trk && req_start == '0 && responder_start == '0;
  endproperty

  // Only LINKSPEED ends a Runtime Link Test, and only in a retrain
  property p_link_test_ends_only_in_linkspeed;
    disable iff (rst || abandoned) clear_busy |->
      in_mbtrain && state == LINKSPEED_S && phy_in_retrain;
  endproperty

  // It hands over with no engine started and no requester test open, so nothing
  // of MBTRAIN remains on the sideband. A requester's test runs from the cycle
  // after its start to its done.
  logic [3:0] requester_tests_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      requester_tests_active <= '0;
    end else begin
      requester_tests_active <=
          requester_tests_active & ~req_done | ~requester_tests_active &
          req_start;
    end
  end

  // At most one of its own tests on each of the pattern writer and reader, and
  // none while a responder on the same engine is started. Rx tests and Tx
  // responders read, and Tx tests and Rx responders write.
  logic [1:0] reader_tests, writer_tests;
  logic start_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) start_seen <= 1'b0;
    else if (start) start_seen <= 1'b1;
  end
  assign reader_tests = req_start[3:2] | requester_tests_active[3:2];
  assign writer_tests = req_start[1:0] | requester_tests_active[1:0];
  property p_one_test_per_pattern_engine;
    disable iff (rst || abandoned)
      $countones(reader_tests) <= 1 &&
          !(|reader_tests && |responder_start[1:0]) &&
      $countones(writer_tests) <= 1 &&
          !(|writer_tests && |responder_start[3:2]) &&
      $countones(req_start) <= 1;
  endproperty

  // Each substate initiates its tests from the side that the spec specifies.
  // Centering is Tx initiated, Vref and deskew are Rx initiated, and LINKSPEED
  // runs a Tx point test.
  property p_tests_initiated_from_specified_side;
    disable iff (rst || abandoned)
      (|req_start[1:0] |-> state inside {4'd5, 4'd7, 4'd10, LINKSPEED_S}) and
      (req_start[1] |-> state != LINKSPEED_S) and
      (|req_start[3:2] |-> state inside {4'd0, 4'd1, 4'd6, 4'd8, 4'd9});
  endproperty

  // Remote also runs just one test in LINKSPEED, a Tx point test. Its
  // responder is started once there. A drop before the test is over abandons
  // the test, and nothing more is then started in LINKSPEED.
  logic linkspeed_responder_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      linkspeed_responder_seen <= 1'b0;
    end else begin
      linkspeed_responder_seen <= state == LINKSPEED_S &&
          (linkspeed_responder_seen || responder_start[0]);
    end
  end
  property p_one_responder_run_in_linkspeed;
    disable iff (rst || abandoned) state == LINKSPEED_S |->
      responder_start[3:1] == '0 && (!(linkspeed_responder_seen &&
          !$past(responder_start[0])) ||
                               !responder_start[0]);
  endproperty

  // It writes no Rx width while one of its Rx tests or a Tx responder may hold
  // the pattern reader, as the reader decodes the lanes with it. An abandoned
  // Tx point test holds it for one more cycle.
  property p_rx_width_written_with_reader_idle;
    disable iff (rst || abandoned)
      rx_width_valid |-> reader_tests == '0 && responder_start[1:0] == '0 &&
                   !$past(responder_start[0]);
  endproperty

  // It writes no Tx width while one of its Tx tests or an Rx responder may have
  // a burst of the pattern writer open, which is sent on those Lanes
  property p_lane_map_written_only_while_quiet;
    disable iff (rst || abandoned)
      tx_width_valid |-> writer_tests == '0 && responder_start[3:2] == '0;
  endproperty

  // It requests no new rate while one of its Tx tests or an Rx responder may
  // hold the pattern writer, which runs on the clock of the rate
  property p_rate_req_only_with_writer_idle;
    disable iff (rst || abandoned)
      freq_valid |-> writer_tests == '0 && responder_start[3:2] == '0;
  endproperty

  // It starts nothing, writes no width and does not assert done before its
  // first start
  property p_no_activity_before_start;
    !(start_seen || start) |->
      req_start == '0 && responder_start == '0 && !done && !tx_width_valid &&
          !rx_width_valid;
  endproperty
  property p_no_engine_started_at_handover;
    disable iff (rst || abandoned)
      state inside {TO_PHYRETRAIN, TO_LINKINIT} |->
        req_start == '0 && requester_tests_active == '0 &&
            responder_start == '0;
  endproperty

  // LINKSPEED runs only Tx tests, so by the handover the responders that drive
  // the writer have been off for some time, and their bursts have long been
  // sent. Its own requesters finish their bursts before they are done
  // (pattern_writer_client_props).
  localparam int MIN_RESPONDER_IDLE_CYCLES = 5;
  logic [2:0] responder_idle_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) responder_idle_cycles <= '0;
    else if (responder_start[3:2] != '0) responder_idle_cycles <= '0;
    else if (responder_idle_cycles != '1) begin
      responder_idle_cycles <= responder_idle_cycles + 3'd1;
    end
  end
  property p_responders_idle_before_handover;
    in_mbtrain && !abandoned && state != previous_state &&
      state inside {TO_PHYRETRAIN, TO_LINKINIT} |->
          responder_idle_cycles >= 3'(MIN_RESPONDER_IDLE_CYCLES);
  endproperty

  // Only REPAIR changes the width, so SPEEDIDLE keeps the last one and the map
  // is stable long before the next LINKSPEED
  property p_width_written_only_in_repair;
    disable iff (rst || abandoned) tx_width_valid || rx_width_valid |->
        state == REPAIR;
  endproperty

  // Responder's pattern is stable for as long as it is started, as its test
  // may already be running
  logic [3:0] responder_pattern_changed;
  for (genvar i = 0; i < 4; i++) begin : g_type
    assign responder_pattern_changed[i] = responder_start[i] &&
        $past(responder_start[i]) &&
      responder_pattern[i] != $past(responder_pattern[i]);
  end
  property p_responder_pattern_stable;
    disable iff (rst || abandoned) responder_pattern_changed == '0;
  endproperty

  // Written width is a Logical Lane Map code of the package, or 000b when no
  // degrade is possible, which leads to TRAINERROR
  property p_width_code_defined;
    disable iff (rst || abandoned)
      (tx_width_valid |->
          is_package_lane_map(new_local_map) || new_local_map == '0) and
      (rx_width_valid |->
          is_package_lane_map(new_remote_map) || new_remote_map == '0);
  endproperty

  // 000b width is never handed over, as the error that follows it stops
  // MBTRAIN. MBTrainSM is still in REPAIR in the cycle that shows the error.
  logic unusable_width_written, unusable_width_seen;
  assign unusable_width_written = tx_width_valid && new_local_map == '0 ||
      rx_width_valid && new_remote_map == '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) unusable_width_seen <= 1'b0;
    else if (goto_valid) unusable_width_seen <= 1'b0;
    else if (unusable_width_written) unusable_width_seen <= 1'b1;
  end
  property p_no_handover_without_usable_width;
    unusable_width_seen && !$past(abandoned) |-> state == REPAIR;
  endproperty

  // Clock and Track for the remote's RXCLKCAL run only in that state, while
  // the LTSM still observes it, and always start and stop together
  property p_cal_clock_only_in_rxclkcal;
    disable iff (rst || abandoned) fwclk || trk |-> state == RXCLKCAL;
  endproperty
  property p_cal_clock_and_track_together;
    fwclk == trk;
  endproperty

  // Rate changes in SPEEDIDLE, with no calibration running and no test on
  // the writer, so the clock is stopped. The LTSM accepts a rate only while
  // training continues, and switches to it in the next cycle.
  wire rate_taken = freq_valid && in_mbtrain && start && !abandoned;
  property p_clock_idle_at_rate_change;
    rate_taken || $past(rate_taken) |->
      state == SPEEDIDLE && !fwclk && writer_tests == '0 &&
      responder_start[3:2] == '0;
  endproperty

  // Remote's calibration ran before RXCLKCAL ends, so the clock and Track
  // were requested
  logic cal_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cal_seen <= 1'b0;
    else cal_seen <= state == RXCLKCAL && (cal_seen || fwclk && trk);
  end
  property p_cal_clock_ran_before_rxclkcal_exit;
    disable iff (rst || abandoned)
    state_q == RXCLKCAL && state != RXCLKCAL |-> cal_seen;
  endproperty

  // New rate is requested only in SPEEDIDLE, and never above the maximum that
  // the two sides negotiated
  property p_rate_req_only_in_speedidle;
    freq_valid |-> state == SPEEDIDLE && freq <= max_rate;
  endproperty

  // It stays in SPEEDIDLE until the PHY has locked to the requested rate. The
  // LTSM switches to a rate one cycle after the request, so until then the lock
  // belongs to the previous rate.
  logic [3:0] requested_rate;
  logic rate_req_seen, rate_lock_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      requested_rate <= '0;
      {rate_req_seen, rate_lock_seen} <= '0;
    end else begin
      if (rate_taken) requested_rate <= freq;
      rate_req_seen <= state == SPEEDIDLE && (rate_req_seen || rate_taken);
      rate_lock_seen <= state == SPEEDIDLE &&
        (rate_lock_seen || rate_taken && freq == requested_rate && pll_lock);
    end
  end

  // Each SPEEDIDLE requests one rate
  property p_one_rate_per_speedidle;
    rate_taken && rate_req_seen |-> freq == requested_rate;
  endproperty
  property p_speedidle_exit_after_pll_lock;
    disable iff (rst || abandoned)
    state_q == SPEEDIDLE && state != SPEEDIDLE |-> rate_lock_seen;
  endproperty

  // Error is raised only in MBTRAIN, and never while paused
  property p_error_only_in_mbtrain;
    disable iff (rst || abandoned)
      ($rose(error) |-> in_mbtrain) and (error |-> !substate_paused);
  endproperty

  // Both Lane maps give the same width at the handover to LINKINIT, which
  // LogicalPhy checks in Active, and no width is written then
  function automatic logic [4:0] lane_count(logic [2:0] lane_map_code);
    case (lane_map_code)
      3'b011: return x8_negotiated ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction
  property p_equal_widths_at_linkinit;
    disable iff (rst || abandoned)
      in_mbtrain && state == TO_LINKINIT |->
        lane_count(local_lanes) == lane_count(remote_lanes) &&
            !tx_width_valid &&
        !rx_width_valid;
  endproperty

  // It claims only an offered MBTRAIN message, in one half only, so no other
  // client receives the same packet. Subcodes end at 21h. B5h and BAh with 22h
  // are the runtime recalibration pair that a recalibration flow may still have
  // in flight.
  property p_accepts_only_mbtrain_messages;
    req_rx_ready || rsp_rx_ready |->
      sideband_rx_valid && sideband_rx_data[21:14] inside {8'hB5, 8'hBA} &&
      sideband_rx_data[39:32] <= 8'h21 && !(req_rx_ready && rsp_rx_ready);
  endproperty

  // It clears PHY_IN_RETRAIN before it hands over to LINKINIT
  property p_retrain_flag_cleared_before_linkinit;
    in_mbtrain && state == TO_LINKINIT |-> !phy_in_retrain;
  endproperty

  // MBTRAIN is a chain of sideband handshakes, so the handover to LINKINIT
  // comes at least MIN_MBTRAIN_CYCLES cycles after entry, even after the LTSM
  // stops the module. This spaces the LTSM's scrambler reset pulses.
  property p_min_cycles_before_linkinit;
    in_mbtrain && state == TO_LINKINIT |->
        cycles_in_mbtrain >= MIN_MBTRAIN_CYCLES;
  endproperty

  // TX domain receives which half of MBTRAIN is running as a level, up to
  // RXCLKCAL or from VALTRAINCENTER on, including a handover. At the slowest
  // rate a txDivClk edge comes every seven cycles, so a half that lasts STAY
  // cycles cannot be missed. This also holds in a training that the LTSM
  // abandoned, as the levels still follow it.
  localparam int MIN_HALF_CYCLES = 8;
  logic in_late_half, in_late_half_q, half_changed;
  logic [2:0] cycles_in_half, cycles_in_half_q;
  assign in_late_half = state >= 4'd5 && state != 4'd12;
  assign half_changed = in_late_half != in_late_half_q;
  assign cycles_in_half = half_changed ? '0 : cycles_in_half_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {in_late_half_q, cycles_in_half_q} <= '0;
    end else begin
      in_late_half_q <= in_late_half;
      cycles_in_half_q <= cycles_in_half == '1 ? '1 : cycles_in_half + 3'd1;
    end
  end
  property p_training_half_lasts;
    in_mbtrain && in_mbtrain_q && half_changed |->
        cycles_in_half_q >= 3'(MIN_HALF_CYCLES - 1);
  endproperty

  // LTSM restarts its 8 ms timer on each step or Stall, so a step must
  // accompany every substate transition, within one cycle. Then each substate
  // times out on its own.
  logic state_changed;
  assign state_changed = state != previous_state;
  property p_step_with_state_change;
    disable iff (rst || abandoned) in_mbtrain && step |-> ##[0:1] state_changed;
  endproperty
  property p_state_change_with_step;
    disable iff (rst ||
        abandoned) in_mbtrain && in_mbtrain_q && state_changed |->
      step || $past(step);
  endproperty

  // Substate stays at VALVREF until started and moves only along the
  // mainband training diagram. A handover is left only through a goto.
  localparam logic [3:0] TXSELFCAL = 4'd3, LINKSPEED = 4'd11, REPAIR = 4'd12;
  function automatic logic is_legal_arc(
      logic [3:0] from_state, logic [3:0] to_state);
    if (to_state == from_state) return 1'b1;
    case (from_state)
      LINKSPEED: begin
        return to_state inside {SPEEDIDLE, REPAIR, TXSELFCAL,
            TO_PHYRETRAIN,
                                    TO_LINKINIT};
      end
      REPAIR: return to_state == TXSELFCAL;
      TO_PHYRETRAIN, TO_LINKINIT: begin
        return to_state inside {SPEEDIDLE, REPAIR,
                                                     TXSELFCAL};
      end
      default: return from_state < LINKSPEED && to_state == from_state + 4'd1;
    endcase
  endfunction
  logic [3:0] state_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) state_q <= '0;
    else state_q <= state;
  end

  // Each substate ends with its own exchange after its last test, so no test of
  // this module is open and no responder is started at a transition
  property p_no_test_open_at_state_change;
    disable iff (rst || abandoned)
      in_mbtrain && in_mbtrain_q && state_changed |->
        req_start == '0 && requester_tests_active == '0 &&
            responder_start == '0 &&
        $past(responder_start) == '0;
  endproperty
  property p_state_is_valvref_before_start;
    !start_seen |-> state == '0;
  endproperty
  property p_state_order;
    is_legal_arc(state_q, state);
  endproperty

  // Substate changes only while started or on a goto, until the LTSM stops
  // the module
  property p_state_changes_only_while_started;
    disable iff (rst || abandoned)
    state != state_q |-> $past(start) || $past(goto_valid);
  endproperty

  // Handover is left only on a goto and reaches its target in the next cycle,
  // so the LTSM sees the target in the cycle in which it enters MBTRAIN.
  property p_goto_enters_requested_state;
    (state_q inside {TO_PHYRETRAIN, TO_LINKINIT} && state != state_q |->
       $past(goto_valid)) and
    ($past(goto_valid && !abandoned &&
        state inside {TO_PHYRETRAIN, TO_LINKINIT})
     |-> state == ($past(goto) == 2'd0 ? SPEEDIDLE :
                   $past(goto) == 2'd1 ? TXSELFCAL : REPAIR));
  endproperty

  // Substate is always a defined one, from VALVREF to the handover to
  // LINKINIT
  property p_state_code_defined;
    disable iff (1'b0) state <= TO_LINKINIT;
  endproperty

  // Its reset is asynchronous, so while reset is held it reports nothing
  property p_outputs_low_in_reset;
    disable iff (1'b0) rst |->
      state == '0 && !done && !error && !step && !stall && !substate_paused &&
      !freq_valid && !clear_retrain && !clear_busy && !tx_width_valid &&
      !rx_width_valid && !fwclk && !trk && req_start == '0 &&
          responder_start == '0;
  endproperty

  if (MBTRAIN_IS_DUT) begin : g_mbtrain
    assert_mbtrain_to_ltsm_state_code_defined: assert property (
        p_state_code_defined
    );

    assert_mbtrain_to_ltsm_outputs_low_in_reset: assert property (
        p_outputs_low_in_reset
    );

    assert_mbtrain_to_ltsm_state_is_valvref_before_start: assert property (
        p_state_is_valvref_before_start
    );

    assert_mbtrain_to_ltsm_state_order: assert property (p_state_order);

    assert_mbtrain_to_ltsm_state_changes_only_while_started: assert property (
        p_state_changes_only_while_started
    );

    assert_mbtrain_to_ltsm_goto_enters_requested_state: assert property (
        p_goto_enters_requested_state
    );

    assert_mbtrain_to_ltsm_done_only_at_handover_and_held: assert property (
        p_done_only_at_handover_and_held
    );

    assert_mbtrain_to_ltsm_step_only_while_started: assert property (
        p_step_only_while_started
    );

    assert_mbtrain_to_ltsm_no_activity_outside_mbtrain: assert property (
        p_no_activity_outside_mbtrain
    );

    assert_mbtrain_to_ltsm_link_test_ends_only_in_linkspeed: assert property (
        p_link_test_ends_only_in_linkspeed
    );

    assert_mbtrain_to_ltsm_no_engine_started_at_handover: assert property (
        p_no_engine_started_at_handover
    );

    assert_mbtrain_to_ltsm_responders_idle_before_handover: assert property (
        p_responders_idle_before_handover
    );

    assert_mbtrain_to_ltsm_no_test_open_at_state_change: assert property (
        p_no_test_open_at_state_change
    );

    assert_mbtrain_to_ltsm_one_test_per_pattern_engine: assert property (
        p_one_test_per_pattern_engine
    );

    assert_mbtrain_to_ltsm_tests_initiated_from_specified_side: assert property
        (
            p_tests_initiated_from_specified_side
        );

    assert_mbtrain_to_ltsm_one_responder_run_in_linkspeed: assert property (
        p_one_responder_run_in_linkspeed
    );

    assert_mbtrain_to_ltsm_no_activity_before_start: assert property (
        p_no_activity_before_start
    );

    assert_mbtrain_to_ltsm_rx_width_written_with_reader_idle: assert property (
        p_rx_width_written_with_reader_idle
    );

    assert_mbtrain_to_ltsm_lane_map_written_only_while_quiet: assert property
        (
            p_lane_map_written_only_while_quiet
        );

    assert_mbtrain_to_ltsm_rate_req_only_with_writer_idle: assert property (
        p_rate_req_only_with_writer_idle
    );

    assert_mbtrain_to_ltsm_rate_req_only_in_speedidle: assert property (
        p_rate_req_only_in_speedidle
    );

    assert_mbtrain_to_ltsm_one_rate_per_speedidle: assert property (
        p_one_rate_per_speedidle
    );

    assert_mbtrain_to_ltsm_speedidle_exit_after_pll_lock: assert property (
        p_speedidle_exit_after_pll_lock
    );

    cover_mbtrain_to_ltsm_speedidle_waits_for_pll_lock: cover property (
        state == SPEEDIDLE && !pll_lock [*4] ##1 state == SPEEDIDLE ##[1:$]
        state_q == SPEEDIDLE && state != SPEEDIDLE && !abandoned
    );

    assert_mbtrain_to_ltsm_error_only_in_mbtrain: assert property (
        p_error_only_in_mbtrain
    );

    assert_mbtrain_to_ltsm_retrain_flag_cleared_before_linkinit: assert property
        (
            p_retrain_flag_cleared_before_linkinit
        );

    assert_mbtrain_to_ltsm_equal_widths_at_linkinit: assert property (
        p_equal_widths_at_linkinit
    );

    assert_mbtrain_to_ltsm_accepts_only_mbtrain_messages: assert property (
        p_accepts_only_mbtrain_messages
    );

    assert_mbtrain_to_ltsm_min_cycles_before_linkinit: assert property (
        p_min_cycles_before_linkinit
    );

    assert_mbtrain_to_ltsm_training_half_lasts: assert property (
        p_training_half_lasts
    );

    assert_mbtrain_to_ltsm_cal_clock_only_in_rxclkcal: assert property (
        p_cal_clock_only_in_rxclkcal
    );

    assert_mbtrain_to_ltsm_clock_idle_at_rate_change: assert property (
        p_clock_idle_at_rate_change
    );

    assert_mbtrain_to_ltsm_cal_clock_and_track_together: assert property (
        p_cal_clock_and_track_together
    );

    assert_mbtrain_to_ltsm_cal_clock_ran_before_rxclkcal_exit: assert property (
        p_cal_clock_ran_before_rxclkcal_exit
    );

    assert_mbtrain_to_ltsm_width_written_only_in_repair: assert property (
        p_width_written_only_in_repair
    );

    assert_mbtrain_to_ltsm_responder_pattern_stable: assert property (
        p_responder_pattern_stable
    );

    assert_mbtrain_to_ltsm_width_code_defined: assert property (
        p_width_code_defined
    );

    assert_mbtrain_to_ltsm_no_handover_without_usable_width: assert property (
        p_no_handover_without_usable_width
    );

    assert_mbtrain_to_ltsm_step_with_state_change: assert property (
        p_step_with_state_change
    );

    assert_mbtrain_to_ltsm_state_change_with_step: assert property (
        p_state_change_with_step
    );

    cover_mbtrain_to_ltsm_two_steps: cover property (
        in_mbtrain && step ##1 step [->1]
    );
  end else begin : g_ltsm
    assume_mbtrain_to_ltsm_state_code_defined: assume property (
        p_state_code_defined
    );

    assume_mbtrain_to_ltsm_outputs_low_in_reset: assume property (
        p_outputs_low_in_reset
    );

    assume_mbtrain_to_ltsm_state_is_valvref_before_start: assume property (
        p_state_is_valvref_before_start
    );

    assume_mbtrain_to_ltsm_state_order: assume property (p_state_order);

    assume_mbtrain_to_ltsm_state_changes_only_while_started: assume property (
        p_state_changes_only_while_started
    );

    assume_mbtrain_to_ltsm_goto_enters_requested_state: assume property (
        p_goto_enters_requested_state
    );

    assume_mbtrain_to_ltsm_done_only_at_handover_and_held: assume property (
        p_done_only_at_handover_and_held
    );

    assume_mbtrain_to_ltsm_step_only_while_started: assume property (
        p_step_only_while_started
    );

    assume_mbtrain_to_ltsm_no_activity_outside_mbtrain: assume property (
        p_no_activity_outside_mbtrain
    );

    assume_mbtrain_to_ltsm_link_test_ends_only_in_linkspeed: assume property (
        p_link_test_ends_only_in_linkspeed
    );

    assume_mbtrain_to_ltsm_no_engine_started_at_handover: assume property (
        p_no_engine_started_at_handover
    );

    assume_mbtrain_to_ltsm_responders_idle_before_handover: assume property (
        p_responders_idle_before_handover
    );

    assume_mbtrain_to_ltsm_no_test_open_at_state_change: assume property (
        p_no_test_open_at_state_change
    );

    assume_mbtrain_to_ltsm_one_test_per_pattern_engine: assume property (
        p_one_test_per_pattern_engine
    );

    assume_mbtrain_to_ltsm_tests_initiated_from_specified_side: assume property
        (
            p_tests_initiated_from_specified_side
        );

    assume_mbtrain_to_ltsm_one_responder_run_in_linkspeed: assume property (
        p_one_responder_run_in_linkspeed
    );

    assume_mbtrain_to_ltsm_no_activity_before_start: assume property (
        p_no_activity_before_start
    );

    assume_mbtrain_to_ltsm_rx_width_written_with_reader_idle: assume property (
        p_rx_width_written_with_reader_idle
    );

    assume_mbtrain_to_ltsm_lane_map_written_only_while_quiet: assume property
        (
            p_lane_map_written_only_while_quiet
        );

    assume_mbtrain_to_ltsm_rate_req_only_with_writer_idle: assume property (
        p_rate_req_only_with_writer_idle
    );

    assume_mbtrain_to_ltsm_rate_req_only_in_speedidle: assume property (
        p_rate_req_only_in_speedidle
    );

    assume_mbtrain_to_ltsm_one_rate_per_speedidle: assume property (
        p_one_rate_per_speedidle
    );

    assume_mbtrain_to_ltsm_speedidle_exit_after_pll_lock: assume property (
        p_speedidle_exit_after_pll_lock
    );

    assume_mbtrain_to_ltsm_error_only_in_mbtrain: assume property (
        p_error_only_in_mbtrain
    );

    assume_mbtrain_to_ltsm_retrain_flag_cleared_before_linkinit: assume property
        (
            p_retrain_flag_cleared_before_linkinit
        );

    assume_mbtrain_to_ltsm_equal_widths_at_linkinit: assume property (
        p_equal_widths_at_linkinit
    );

    assume_mbtrain_to_ltsm_accepts_only_mbtrain_messages: assume property (
        p_accepts_only_mbtrain_messages
    );

    assume_mbtrain_to_ltsm_min_cycles_before_linkinit: assume property (
        p_min_cycles_before_linkinit
    );

    assume_mbtrain_to_ltsm_training_half_lasts: assume property (
        p_training_half_lasts
    );

    assume_mbtrain_to_ltsm_cal_clock_only_in_rxclkcal: assume property (
        p_cal_clock_only_in_rxclkcal
    );

    assume_mbtrain_to_ltsm_clock_idle_at_rate_change: assume property (
        p_clock_idle_at_rate_change
    );

    assume_mbtrain_to_ltsm_cal_clock_and_track_together: assume property (
        p_cal_clock_and_track_together
    );

    assume_mbtrain_to_ltsm_cal_clock_ran_before_rxclkcal_exit: assume property (
        p_cal_clock_ran_before_rxclkcal_exit
    );

    assume_mbtrain_to_ltsm_width_written_only_in_repair: assume property (
        p_width_written_only_in_repair
    );

    assume_mbtrain_to_ltsm_responder_pattern_stable: assume property (
        p_responder_pattern_stable
    );

    assume_mbtrain_to_ltsm_width_code_defined: assume property (
        p_width_code_defined
    );

    assume_mbtrain_to_ltsm_no_handover_without_usable_width: assume property (
        p_no_handover_without_usable_width
    );

    assume_mbtrain_to_ltsm_step_with_state_change: assume property (
        p_step_with_state_change
    );

    assume_mbtrain_to_ltsm_state_change_with_step: assume property (
        p_state_change_with_step
    );
  end

endmodule
