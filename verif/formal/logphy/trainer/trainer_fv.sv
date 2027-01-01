// Checks the Trainer against the requirements of each link training step. The
// LTSM, software and the tuner are unconstrained inputs, except for the
// assumptions in trainer_intf_props, which link_training_sm proves for the
// LTSM.

module trainer_fv (
  input logic clk,
  input logic rst,
  input logic [4:0] phyTrainIo_ltsmState,
  input logic phyTrainIo_action_ready,
  input logic phyTrainIo_action_valid,
  input logic phyTrainIo_action_bits_kind,
  input logic phyTrainIo_action_bits_testKind,
  input logic phyTrainIo_result_ready,
  input logic phyTrainIo_result_valid,
  input logic phyTrainIo_eyeDecision_ready,
  input logic phyTrainIo_eyeDecision_valid,
  input logic phyTrainIo_eyeDecision_bits_target,
  input logic phyTrainIo_remoteResult_ready,
  input logic phyTrainIo_remoteResult_valid,
  input logic phyTrainIo_txClockPhase_req_valid,
  input logic [1:0] phyTrainIo_txClockPhase_req_bits,
  input logic phyTrainIo_txClockPhase_done,
  input logic phyTrainIo_mbInitCalStart,
  input logic phyTrainIo_mbInitCalDone,
  input logic phyTrainIo_txSelfCalStart,
  input logic phyTrainIo_rxClkCalStart,
  input logic sw_abort,
  input logic swJobsEn,
  input logic hwFullRate,
  input logic sw_job_valid,
  input logic sw_job_ready,
  input logic sw_job_bits_testKind,
  input logic [1:0] sw_job_bits_clockPhase,
  input logic [4:0] sw_job_bits_substate,
  input logic [1:0] phyTrainIo_action_bits_clockPhase,
  input logic sw_finish,
  input logic sw_repeat,
  input logic sw_refused,
  input logic autoFinishEn,
  input logic [23:0] finishWatermark,
  input logic [23:0] phyTrainIo_residencyLeft,
  input logic phyTrainIo_eyeDecision_bits_kind,
  input logic sw_jobBusy,
  input logic [3:0] sw_fifoLevel,
  input logic sw_calDone,
  input logic sw_calPending,
  input logic sw_fail,
  input logic phyTrainIo_fail,
  input logic phyTrainIo_cap4GT,
  input logic phyTrainIo_txHold,
  input logic phyTrainIo_rxHold,
  input logic sw_phaseDone,
  input logic sw_phaseReq_valid,
  input logic [1:0] sw_phaseReq_bits,
  input logic sw_txHold,
  input logic sw_rxHold,
  input logic [7:0] sw_ourEdges_left,
  input logic [7:0] sw_ourEdges_right,
  input logic [7:0] phyTrainIo_eyeEdges_left,
  input logic [7:0] phyTrainIo_eyeEdges_right,
  input logic remote_edges_valid,
  input logic [7:0] remote_edges_bits_left,
  input logic [7:0] remote_edges_bits_right,
  input logic remote_swing_valid,
  input logic [4:0] remote_swing_bits,
  input logic sw_remoteEdges_valid,
  input logic [7:0] sw_remoteEdges_bits_left,
  input logic [7:0] sw_remoteEdges_bits_right,
  input logic sw_remoteSwing_valid,
  input logic [4:0] sw_remoteSwing_bits,
  input logic sw_sweepWaiting,
  input logic sw_result_valid,
  input logic hw_result_valid,
  input logic sw_active,
  input logic hw_active,
  input logic swActive,
  input logic hw_finish,
  input logic hw_refused,
  input logic [15:0] local_result_lane_pass,
  input logic phyTrainIo_result_bits_validPass,
  input logic phyTrainIo_result_bits_cumulative_valid,
  input logic phyTrainIo_result_bits_cumulative_bits,
  input logic [15:0] phyTrainIo_result_bits_used,
  input logic [15:0] remote_result_lane_pass,
  input logic phyTrainIo_remoteResult_bits_validPass,
  input logic phyTrainIo_remoteResult_bits_cumulative_valid,
  input logic phyTrainIo_remoteResult_bits_cumulative_bits,
  input logic [15:0] phyTrainIo_remoteResult_bits_used,
  input logic hw_abort,
  input logic sw_result_ready,
  input logic hw_result_ready,
  input logic [19:0] sw_result_bits_passVec,
  input logic sw_result_bits_aggregatePass,
  input logic [3:0] sw_result_bits_seq,
  input logic sw_result_bits_isRemote,
  input logic [19:0] hw_result_bits_passVec,
  input logic hw_result_bits_aggregatePass,
  input logic [3:0] hw_result_bits_seq,
  input logic hw_result_bits_isRemote,
  input logic [3:0] hw_fifoLevel,
  input logic sw_overflow,
  input logic hw_overflow,
  input logic [3:0] phyTrainIo_speedMode,
  input logic [4:0] sw_substate,
  input logic [4:0] hw_substate,
  input logic [3:0] sw_speed,
  input logic [3:0] hw_speed,
  input logic [23:0] sw_residencyLeft,
  input logic [23:0] hw_residencyLeft,
  input logic sw_waitingForJob,
  input logic hw_waitingForJob,
  input logic hw_jobBusy,
  input logic hw_job_ready,
  input logic hw_sweepWaiting,
  input logic hw_phaseReq_valid,
  input logic [1:0] hw_phaseReq_bits,
  input logic hw_calPending,
  input logic hw_calDone,
  input logic hw_phaseDone,
  input logic hw_txHold,
  input logic hw_rxHold,
  input logic hw_remoteEdges_valid,
  input logic [7:0] hw_remoteEdges_bits_left,
  input logic [7:0] hw_remoteEdges_bits_right,
  input logic hw_remoteSwing_valid,
  input logic [4:0] hw_remoteSwing_bits
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  /////////////////
  // LTSM states //
  /////////////////
  localparam logic [4:0] S_RESET = 5'h00, S_SBINIT = 5'h01;
  localparam logic [4:0] S_MBINIT_PARAM = 5'h02, S_MBINIT_CAL = 5'h03;
  localparam logic [4:0] S_MBINIT_REPAIRMB = 5'h07;
  localparam logic [4:0] S_VALVREF = 5'h08, S_DATAVREF = 5'h09;
  localparam logic [4:0] S_SPEEDIDLE = 5'h0A;
  localparam logic [4:0] S_TXSELFCAL = 5'h0B, S_RXCLKCAL = 5'h0C;
  localparam logic [4:0] S_VALTRAINCENTER = 5'h0D, S_VALTRAINVREF = 5'h0E;
  localparam logic [4:0] S_DATATRAINCENTER1 = 5'h0F;
  localparam logic [4:0] S_DATATRAINVREF = 5'h10, S_RXDESKEW = 5'h11;
  localparam logic [4:0] S_DATATRAINCENTER2 = 5'h12, S_LINKSPEED = 5'h13;
  localparam logic [4:0] S_REPAIR = 5'h14, S_PHYRETRAIN = 5'h15;
  localparam logic [4:0] S_LINKINIT = 5'h16, S_ACTIVE = 5'h17;
  localparam logic [4:0] S_TRAINERROR = 5'h18;

  localparam logic RUN_TEST = 1'b0, FINISH_STATE = 1'b1;
  localparam logic EYE_SWEEP = 1'b1;
  localparam logic [1:0] PHASE_LEFT = 2'd1, PHASE_RIGHT = 2'd2;
  localparam logic TO_TX_REQUESTER = 1'b0, TO_RX_RESPONDER = 1'b1;
  localparam logic SWEEP_REPEAT = 1'b0, SWEEP_FINISH = 1'b1;

  logic [4:0] state;
  assign state = phyTrainIo_ltsmState;

  // LINKSPEED is excluded, because MBTrainSM runs the test of that sub-state
  function automatic logic is_rx_initiated(logic [4:0] checked_state);
    return checked_state inside {S_VALVREF, S_DATAVREF, S_VALTRAINVREF,
                                 S_DATATRAINVREF, S_RXDESKEW};
  endfunction
  function automatic logic is_tx_initiated(logic [4:0] checked_state);
    return checked_state inside {S_VALTRAINCENTER, S_DATATRAINCENTER1,
                                 S_DATATRAINCENTER2};
  endfunction
  function automatic logic has_operation(logic [4:0] checked_state);
    return is_rx_initiated(checked_state) || is_tx_initiated(checked_state);
  endfunction

  logic [4:0] state_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) state_q <= S_RESET;
    else state_q <= state;
  end

  logic state_entered;
  assign state_entered = state != state_q;

  ////////////////
  // Handshakes //
  ////////////////
  logic action_accepted, run_test_accepted, finish_accepted, result_accepted,
        remote_result_accepted;
  assign action_accepted = phyTrainIo_action_valid && phyTrainIo_action_ready;
  assign run_test_accepted =
    action_accepted && phyTrainIo_action_bits_kind == RUN_TEST;
  assign finish_accepted =
    action_accepted && phyTrainIo_action_bits_kind == FINISH_STATE;
  assign result_accepted = phyTrainIo_result_valid && phyTrainIo_result_ready;
  assign remote_result_accepted =
    phyTrainIo_remoteResult_valid && phyTrainIo_remoteResult_ready;

  logic decision_accepted, tx_decision_accepted, rx_decision_accepted;
  assign decision_accepted =
    phyTrainIo_eyeDecision_valid && phyTrainIo_eyeDecision_ready;
  assign tx_decision_accepted = decision_accepted &&
    phyTrainIo_eyeDecision_bits_target == TO_TX_REQUESTER;
  assign rx_decision_accepted = decision_accepted &&
    phyTrainIo_eyeDecision_bits_target == TO_RX_RESPONDER;

  logic phase_req_pending;
  logic phase_req_accepted, phase_req_completed;
  assign phase_req_accepted =
    phyTrainIo_txClockPhase_req_valid && !phase_req_pending;
  assign phase_req_completed = phyTrainIo_txClockPhase_done;

  // Software completes a calibration when it sets done. The hardware default
  // completes a calibration in the cycle of the request.
  logic software_selected;
  logic calibration_completed;
  assign calibration_completed =
    sw_calPending && (sw_calDone || !software_selected);

  /////////////////////////////////
  // Events of the current state //
  /////////////////////////////////
  // The registered flags include all events up to the previous cycle
  logic finish_seen_q, calibration_seen_q, rx_clock_cal_start_seen_q,
        init_cal_done_seen_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      finish_seen_q <= 1'b0;
      calibration_seen_q <= 1'b0;
      rx_clock_cal_start_seen_q <= 1'b0;
      init_cal_done_seen_q <= 1'b0;
    end else begin
      finish_seen_q <= (!state_entered && finish_seen_q) || finish_accepted;
      calibration_seen_q <=
        (!state_entered && calibration_seen_q) || calibration_completed;
      rx_clock_cal_start_seen_q <=
        (!state_entered && rx_clock_cal_start_seen_q) ||
        phyTrainIo_rxClkCalStart;
      init_cal_done_seen_q <=
        (!state_entered && init_cal_done_seen_q) || phyTrainIo_mbInitCalDone;
    end
  end

  logic finish_seen, calibration_seen, rx_clock_cal_start_seen;
  assign finish_seen = !state_entered && finish_seen_q;
  assign calibration_seen = !state_entered && calibration_seen_q;
  assign rx_clock_cal_start_seen = !state_entered && rx_clock_cal_start_seen_q;

  logic local_test_pending, local_test_is_sweep;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      local_test_pending <= 1'b0;
      local_test_is_sweep <= 1'b0;
    end else if (state_entered) begin
      local_test_pending <= 1'b0;
    end else if (run_test_accepted) begin
      local_test_pending <= 1'b1;
      local_test_is_sweep <= phyTrainIo_action_bits_testKind == EYE_SWEEP;
    end else if (result_accepted) begin
      local_test_pending <= 1'b0;
    end
  end

  logic tx_decision_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) tx_decision_pending <= 1'b0;
    else if (state_entered) tx_decision_pending <= 1'b0;
    else if (result_accepted && local_test_is_sweep && is_tx_initiated(state)) begin
      tx_decision_pending <= 1'b1;
    end else if (tx_decision_accepted) tx_decision_pending <= 1'b0;
  end

  // LTSM RESET state samples which side tunes. The selection is constant
  // in all other states, so one side handles each exchange from start to end.
  always_ff @(posedge clk or posedge rst) begin
    if (rst) software_selected <= 1'b0;
    else if (state == S_RESET) software_selected <= swJobsEn;
  end

  logic hardware_full_rate_allowed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) hardware_full_rate_allowed <= 1'b0;
    else if (state == S_RESET) hardware_full_rate_allowed <= hwFullRate;
  end

  logic [1:0] cycles_in_state;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_in_state <= '0;
    else if (state_entered) cycles_in_state <= '0;
    else if (cycles_in_state != '1) cycles_in_state <= cycles_in_state + 2'd1;
  end

  logic [1:0] cycles_since_last_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_last_pending <= '0;
    else if (state_entered || rx_decision_pending || phase_req_pending) begin
      cycles_since_last_pending <= '0;
    end else if (cycles_since_last_pending != '1) begin
      cycles_since_last_pending <= cycles_since_last_pending + 2'd1;
    end
  end

  logic watermark_reached;
  assign watermark_reached = autoFinishEn &&
    phyTrainIo_residencyLeft < finishWatermark;

  // Finish and repeat in the same cycle do not count as an answer
  logic rx_decision_pending, software_finish_seen, software_repeat_seen,
        software_answer_seen;
  assign software_answer_seen = software_finish_seen || software_repeat_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      software_finish_seen <= 1'b0;
      software_repeat_seen <= 1'b0;
    end else if (!has_operation(state) || rx_decision_accepted) begin
      software_finish_seen <= 1'b0;
      software_repeat_seen <= 1'b0;
    end else if (rx_decision_pending && !software_answer_seen &&
                 (sw_finish != sw_repeat)) begin
      software_finish_seen <= sw_finish;
      software_repeat_seen <= sw_repeat;
    end
  end

  always_ff @(posedge clk or posedge rst) begin
    if (rst) rx_decision_pending <= 1'b0;
    else if (!has_operation(state)) rx_decision_pending <= 1'b0;
    else if (remote_result_accepted) rx_decision_pending <= 1'b1;
    else if (rx_decision_accepted) rx_decision_pending <= 1'b0;
  end

  logic [8:0] phase_wait_cycles;
  logic software_phase_answer_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      phase_req_pending <= 1'b0;
      phase_wait_cycles <= '0;
      software_phase_answer_seen <= 1'b0;
    end else if (!has_operation(state)) begin
      phase_req_pending <= 1'b0;
      phase_wait_cycles <= '0;
      software_phase_answer_seen <= 1'b0;
    end else if (phase_req_accepted) begin
      phase_req_pending <= 1'b1;
      phase_wait_cycles <= '0;
      software_phase_answer_seen <= 1'b0;
    end else if (phase_req_completed) begin
      phase_req_pending <= 1'b0;
      software_phase_answer_seen <= 1'b0;
    end else if (phase_req_pending) begin
      if (phase_wait_cycles != '1) begin
        phase_wait_cycles <= phase_wait_cycles + 9'd1;
      end
      if (sw_phaseDone) software_phase_answer_seen <= 1'b1;
    end
  end

  wire phase_req_waiting = phase_req_pending && !phase_req_completed;

  //////////////////////
  // LTSM obligations //
  //////////////////////
  trainer_intf_props #(.LTSM_IS_DUT(1'b0)) u_ltsm (
    .clk, .rst, .in_part(1'b1), .state,
    .action_valid(phyTrainIo_action_valid),
    .action_ready(phyTrainIo_action_ready),
    .action_kind(phyTrainIo_action_bits_kind),
    .action_test(phyTrainIo_action_bits_testKind),
    .result_valid(phyTrainIo_result_valid),
    .result_ready(phyTrainIo_result_ready),
    .init_cal_done(phyTrainIo_mbInitCalDone),
    .tx_sweep_decision_accepted(tx_decision_accepted),
    .tx_sweep_decision_is_finish(phyTrainIo_eyeDecision_bits_kind),
    .engine_start(1'b0), .engine_done(1'b0), .engine_is_sweep(1'b0), .engine_results_valid(1'b0));

  /////////////////
  // Calibration //
  /////////////////
  // The hardware default has no calibration to perform, so no delay is allowed
  assert_trainer_hardware_calibration_without_delay: assert property (
      sw_calPending && !software_selected |=> !sw_calPending
  );

  assert_trainer_default_tuner_calibration_done_on_req: assert property (
      hw_calDone == hw_calPending
  );

  assert_trainer_default_tuner_phase_done_on_req: assert property (
      hw_phaseDone == hw_phaseReq_valid
  );

  assert_trainer_init_cal_done_after_calibration: assert property (
      phyTrainIo_mbInitCalDone && state == S_MBINIT_CAL |-> calibration_seen
  );

  assert_trainer_finish_after_calibration: assert property (
      finish_accepted && state inside {S_TXSELFCAL, S_RXCLKCAL} |->
        calibration_seen
  );

  assert_trainer_rx_clock_cal_after_remote_clock: assert property (
      sw_calPending && state == S_RXCLKCAL |-> rx_clock_cal_start_seen
  );

  ////////////////
  // Operations //
  ////////////////
  // Tests are allowed only in the steps that define an operation, never in a
  // calibration state
  assert_trainer_test_only_in_operation_state: assert property (
      run_test_accepted |-> has_operation(state)
  );

  // Hardware default skips every operation, which the spec permits, so the
  // hardware side runs no test
  assert_trainer_hardware_runs_no_test: assert property (
      phyTrainIo_action_valid && phyTrainIo_action_bits_kind == RUN_TEST |->
        software_selected
  );

  assert_trainer_unselected_software_end_refused: assert property (
      (sw_finish || sw_abort) && !software_selected |->
        sw_refused
  );

  assert_trainer_hardware_finishes_without_delay: assert property (
      !software_selected && has_operation(state) && !state_entered &&
        !finish_seen && cycles_since_last_pending == 2'd3 &&
        !phase_req_pending |->
        phyTrainIo_action_valid && phyTrainIo_action_bits_kind == FINISH_STATE
  );

  assert_trainer_result_accepted_unless_busy: assert property (
      phyTrainIo_result_valid && !sw_jobBusy && !phase_req_pending &&
        !phyTrainIo_remoteResult_valid |-> phyTrainIo_result_ready
  );

  assert_trainer_tx_decision_valid_when_pending: assert property (
      tx_decision_pending && !rx_decision_pending |->
        phyTrainIo_eyeDecision_valid &&
        phyTrainIo_eyeDecision_bits_target == TO_TX_REQUESTER
  );

  assert_trainer_tx_decision_only_when_pending: assert property (
      phyTrainIo_eyeDecision_valid &&
        phyTrainIo_eyeDecision_bits_target == TO_TX_REQUESTER |->
        tx_decision_pending
  );

  assert_trainer_hardware_rx_decision_without_delay: assert property (
      rx_decision_pending && $past(rx_decision_pending) &&
        !software_selected |->
        phyTrainIo_eyeDecision_valid &&
        phyTrainIo_eyeDecision_bits_target == TO_RX_RESPONDER
  );

  // With software selected, a step ends only on a software finish, on an abort
  // or at the watermark. A request from an earlier step must not end the
  // current step.
  logic step_end_request_seen_q;
  wire step_end_requested = sw_finish && !sw_sweepWaiting || sw_abort;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      step_end_request_seen_q <= 1'b0;
    end else begin
      step_end_request_seen_q <=
        !state_entered && step_end_request_seen_q || step_end_requested;
    end
  end

  assert_trainer_software_finish_only_on_request: assert property (
      finish_accepted && software_selected && has_operation(state) |->
        watermark_reached || step_end_requested ||
        !state_entered && step_end_request_seen_q
  );

  // Abort also ends the step, with or without a pending job. After an abort
  // no new test starts, and only a test in progress or a phase request of the
  // remote may delay the finish. An abort after the finish has no effect.
  logic abort_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) abort_seen <= 1'b0;
    else if (state_entered || finish_accepted) abort_seen <= 1'b0;
    else if (sw_abort && software_selected) abort_seen <= 1'b1;
  end

  assert_trainer_abort_finishes_step: assert property (
      abort_seen && !state_entered && !sw_abort && has_operation(state) &&
        !finish_seen_q && !local_test_pending && !phase_req_pending &&
        !phyTrainIo_txClockPhase_req_valid |->
        phyTrainIo_action_valid && phyTrainIo_action_bits_kind == FINISH_STATE
  );

  assert_trainer_no_test_after_abort: assert property (
      abort_seen && !state_entered && !finish_seen_q |-> !run_test_accepted
  );

  cover_trainer_abort_without_job: cover property (
      sw_abort && software_selected && sw_waitingForJob ##[1:$]
      finish_accepted
  );

  assert_trainer_rx_decision_after_software_answer: assert property (
      rx_decision_accepted && software_selected |->
        software_answer_seen || watermark_reached
  );

  assert_trainer_rx_decision_matches_software_answer: assert property (
      rx_decision_accepted && software_selected |->
        phyTrainIo_eyeDecision_bits_kind ==
        (software_repeat_seen ? SWEEP_REPEAT : SWEEP_FINISH)
  );

  assert_trainer_software_job_only_when_awaited: assert property (
      sw_job_ready |-> software_selected && sw_waitingForJob
  );

  assert_trainer_hardware_job_only_when_awaited: assert property (
      hw_job_ready |-> !software_selected && hw_waitingForJob
  );

  // Exceptions are an end request from the same side and a phase request of
  // the remote, because no test may start under either
  logic step_end_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) step_end_pending <= 1'b0;
    else if (state_entered || finish_accepted) step_end_pending <= 1'b0;
    else if (step_end_requested) step_end_pending <= 1'b1;
  end

  assert_trainer_awaited_job_accepted_without_delay: assert property (
      software_selected && sw_waitingForJob && sw_job_valid && !state_entered &&
        !sw_finish && !sw_abort && !step_end_pending &&
        !phyTrainIo_txClockPhase_req_valid && !phase_req_pending |->
        sw_job_ready
  );

  cover_trainer_hardware_job_accepted: cover property (hw_job_ready);

  // LTSM can change the sub-state without a request of the trainer, so a
  // job names the sub-state it applies to. A job for another sub-state is
  // refused. The test of an accepted job has the kind and the clock phase that
  // the job requests.
  logic accepted_job_test_kind;
  logic [1:0] accepted_job_clock_phase;
  wire job_accepted = sw_job_valid && sw_job_ready;
  always_ff @(posedge clk) begin
    if (job_accepted && sw_job_bits_substate == state) begin
      accepted_job_test_kind <= sw_job_bits_testKind;
      accepted_job_clock_phase <= sw_job_bits_clockPhase;
    end
  end

  // A job requests one of the three defined phases. The vendor register block
  // maps the undefined value to Center, and a vendor trainer drives the enum.
  assume_trainer_job_clock_phase_legal: assume property (
      sw_job_valid |-> sw_job_bits_clockPhase != 2'd3
  );

  assert_trainer_action_clock_phase_legal: assert property (
      phyTrainIo_action_valid |-> phyTrainIo_action_bits_clockPhase != 2'd3
  );

  assert_trainer_job_for_other_state_refused: assert property (
      job_accepted && sw_job_bits_substate != state |-> sw_refused
  );

  assert_trainer_test_matches_accepted_job: assert property (
      run_test_accepted |->
        phyTrainIo_action_bits_testKind == accepted_job_test_kind &&
        phyTrainIo_action_bits_clockPhase == accepted_job_clock_phase
  );

  cover_trainer_test_with_shifted_clock_phase: cover property (
      run_test_accepted && phyTrainIo_action_bits_clockPhase != 2'd0
  );

  assert_trainer_invalid_repeat_refused: assert property (
      sw_repeat && (!rx_decision_pending || sw_finish) |->
        sw_refused
  );

  assert_trainer_rx_decision_only_when_pending: assert property (
      phyTrainIo_eyeDecision_valid &&
        phyTrainIo_eyeDecision_bits_target == TO_RX_RESPONDER |->
        rx_decision_pending
  );

  cover_trainer_rx_sweep_repeat_then_finish: cover property (
      rx_decision_accepted && software_selected &&
        phyTrainIo_eyeDecision_bits_kind == SWEEP_REPEAT
      ##[1:$] rx_decision_accepted &&
        phyTrainIo_eyeDecision_bits_kind == SWEEP_FINISH
  );

  assert_trainer_one_remote_result_at_a_time: assert property (
      rx_decision_pending |-> !phyTrainIo_remoteResult_ready
  );

  //////////////////////
  // Training failure //
  //////////////////////
  // A failure reported by the tuner has an effect only in MBINIT and MBTRAIN
  wire is_training_state = state inside {[S_MBINIT_PARAM:S_REPAIR]};
  wire fail_request_valid = sw_fail && software_selected && is_training_state;

  // Accepted failure stays set until training ends, so a paused LTSM only
  // delays the failure
  logic fail_seen_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      fail_seen_q <= 1'b0;
    end else begin
      fail_seen_q <=
        (fail_seen_q || fail_request_valid) && is_training_state;
    end
  end

  assert_trainer_software_fail_reported_to_ltsm: assert property (
      fail_request_valid |-> phyTrainIo_fail
  );

  assert_trainer_fail_held_during_training: assert property (
      fail_seen_q && is_training_state |-> phyTrainIo_fail
  );

  assert_trainer_fail_only_from_software: assert property (
      phyTrainIo_fail |->
        is_training_state && (fail_seen_q || fail_request_valid)
  );

  assert_trainer_invalid_fail_refused: assert property (
      sw_fail && !fail_request_valid |-> sw_refused
  );

  cover_trainer_fail_held_during_training: cover property (
      fail_request_valid ##1 phyTrainIo_fail && !sw_fail
  );

  // Hardware tuner supports training only at 4 GT/s. The LTSM therefore
  // advertises no higher rate while the hardware side is selected, unless
  // software allowed every rate for the hardware side in the RESET state.
  assert_trainer_rate_cap_on_hardware_side: assert property (
      phyTrainIo_cap4GT ==
        (!software_selected && !hardware_full_rate_allowed)
  );

  cover_trainer_hardware_full_rate: cover property (
      !software_selected && !phyTrainIo_cap4GT
  );

  /////////////////////////////////////
  // Clock phase for the remote test //
  /////////////////////////////////////
  // done is asserted only for a pending request
  assert_trainer_phase_done_only_when_pending: assert property (
      phyTrainIo_txClockPhase_done |-> phase_req_pending
  );

  // Tuner controls the phase. The hardware default keeps the reset codes,
  // so no delay is allowed.
  assert_trainer_hardware_phase_done_without_delay: assert property (
      phase_req_pending && !software_selected |-> phase_wait_cycles <= 9'd1
  );

  assert_trainer_phase_req_visible_to_software: assert property (
      phase_req_waiting |-> sw_phaseReq_valid &&
        sw_phaseReq_bits == phyTrainIo_txClockPhase_req_bits
  );

  assert_trainer_no_unrequested_phase_req: assert property (
      sw_phaseReq_valid |-> phase_req_waiting
  );

  assert_trainer_phase_done_after_software_answer: assert property (
      phase_req_completed && software_selected |-> software_phase_answer_seen
  );

  assert_trainer_software_answer_completes_phase_req: assert property (
      phase_req_waiting && software_selected && sw_phaseDone &&
        has_operation(state) |=>
        phase_req_completed
  );

  assert_trainer_invalid_phase_answer_refused: assert property (
      sw_phaseDone && !(phase_req_waiting && software_selected) |->
        sw_refused
  );

  // Hardware default determines no edges and reports 0 for both
  assert_trainer_eye_edges_from_selected_side: assert property (
      {phyTrainIo_eyeEdges_right, phyTrainIo_eyeEdges_left} ==
        (software_selected ? {sw_ourEdges_right, sw_ourEdges_left} : 16'h0)
  );

  assert_trainer_holds_visible_to_software: assert property (
      sw_txHold == phyTrainIo_txHold &&
        sw_rxHold == phyTrainIo_rxHold
  );

  ////////////
  // Covers //
  ////////////
  // MBINIT.CAL completes
  cover_trainer_init_cal_done: cover property (phyTrainIo_mbInitCalDone);

  cover_trainer_tx_self_cal_done: cover property (
      finish_accepted && state == S_TXSELFCAL
  );

  cover_trainer_rx_clock_cal_done: cover property (
      finish_accepted && state == S_RXCLKCAL
  );

  cover_trainer_hardware_finishes_step: cover property (
      !software_selected && finish_accepted && state == S_VALTRAINCENTER
  );

  cover_trainer_software_job_then_finish: cover property (
      result_accepted && sw_jobBusy && state == S_VALTRAINCENTER
        ##[1:$] finish_accepted
  );

  cover_trainer_tx_decision_accepted: cover property (tx_decision_accepted);

  cover_trainer_rx_decision_accepted: cover property (rx_decision_accepted);

  cover_trainer_tx_decision_after_aborted_sweep: cover property (
      local_test_pending && local_test_is_sweep && sw_abort ##[1:$]
      tx_decision_accepted
  );

  cover_trainer_result_accepted_with_full_fifo: cover property (
      result_accepted && !sw_jobBusy && sw_fifoLevel == 4'd8
  );

  cover_trainer_left_phase_answered: cover property (
      phase_req_accepted && phyTrainIo_txClockPhase_req_bits == PHASE_LEFT &&
        software_selected ##[1:$] phase_req_completed
  );

  cover_trainer_phase_req_after_abandoned_req: cover property (
      phase_req_pending ##1 state == S_TRAINERROR ##[1:$] phase_req_completed
  );

  ////////////////
  // Tuner port //
  ////////////////
  // Software and the tuner read the same status, which is the sub-state, the
  // rate and the residency from the LTSM, and whether a job is awaited
  assert_trainer_status_matches_ltsm: assert property (
      sw_substate == state && sw_speed == phyTrainIo_speedMode &&
      sw_residencyLeft == phyTrainIo_residencyLeft
  );

  assert_trainer_status_equal_on_both_sides: assert property (
      {hw_substate, hw_speed, hw_residencyLeft, hw_waitingForJob, hw_jobBusy,
       hw_sweepWaiting, hw_phaseReq_valid, hw_phaseReq_bits, hw_calPending,
       hw_txHold, hw_rxHold, hw_remoteEdges_valid, hw_remoteEdges_bits_left,
       hw_remoteEdges_bits_right, hw_remoteSwing_valid, hw_remoteSwing_bits} ==
      {sw_substate, sw_speed, sw_residencyLeft, sw_waitingForJob, sw_jobBusy,
       sw_sweepWaiting, sw_phaseReq_valid, sw_phaseReq_bits, sw_calPending,
       sw_txHold, sw_rxHold, sw_remoteEdges_valid, sw_remoteEdges_bits_left,
       sw_remoteEdges_bits_right, sw_remoteSwing_valid, sw_remoteSwing_bits}
  );

  assert_trainer_job_awaited_only_when_allowed: assert property (
      sw_waitingForJob |->
        has_operation(state) && !sw_jobBusy && !watermark_reached
  );

  cover_trainer_job_awaited: cover property (
      sw_waitingForJob ##1 !sw_waitingForJob && has_operation(state)
  );

  assert_trainer_active_flags_match_selected_side: assert property (
      swActive == software_selected && sw_active == software_selected &&
      hw_active == !software_selected
  );

  assert_trainer_software_result_only_if_selected: assert property (
      sw_result_valid |-> software_selected
  );

  assert_trainer_hardware_result_only_if_selected: assert property (
      hw_result_valid |-> !software_selected
  );

  assert_trainer_unselected_hardware_finish_refused: assert property (
      software_selected && hw_finish |-> hw_refused
  );

  assert_trainer_sweep_waiting_until_answer: assert property (
      software_selected |->
        sw_sweepWaiting == (rx_decision_pending && !software_answer_seen)
  );

  cover_trainer_sweep_waiting: cover property (
      software_selected && sw_sweepWaiting
  );

  // Eye edges and swing reported by the remote. The LTSM RESET state clears the
  // edges. The swing remains valid until the next MBINIT.PARAM replaces it.
  logic [15:0] remote_edges_q;
  logic remote_edges_seen, remote_swing_seen;
  logic [4:0] remote_swing_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      remote_edges_q <= '0;
      remote_edges_seen <= 1'b0;
      remote_swing_q <= '0;
      remote_swing_seen <= 1'b0;
    end else begin
      if (remote_edges_valid) begin
        remote_edges_q <= {remote_edges_bits_right, remote_edges_bits_left};
        remote_edges_seen <= 1'b1;
      end
      if (state == S_RESET) remote_edges_seen <= 1'b0;
      if (remote_swing_valid) begin
        remote_swing_q <= remote_swing_bits;
        remote_swing_seen <= 1'b1;
      end
    end
  end

  assert_trainer_remote_edges_held_until_reset_state: assert property (
      sw_remoteEdges_valid == remote_edges_seen && (!remote_edges_seen ||
        {sw_remoteEdges_bits_right, sw_remoteEdges_bits_left} ==
        remote_edges_q)
  );

  assert_trainer_remote_swing_held: assert property (
      sw_remoteSwing_valid == remote_swing_seen &&
        (!remote_swing_seen || sw_remoteSwing_bits == remote_swing_q)
  );

  cover_trainer_remote_swing_cleared_by_reset: cover property (
      disable iff (1'b0) sw_remoteSwing_valid ##1 rst ##[1:$]
        !rst && !sw_remoteSwing_valid
  );

  cover_trainer_remote_edges_cleared: cover property (
      sw_remoteEdges_valid ##[1:$] !sw_remoteEdges_valid
  );

  /////////////////
  // Result FIFO //
  /////////////////
  // Each stored result reaches the selected side once and in order. An entry
  // has one pass bit per data Lane and one for Valid. The bits of Track and of
  // the clock Lanes are always set, because no test covers these Lanes. An
  // entry also has the combined pass bit, whether the remote sent the result,
  // and a sequence number that counts the stored results. The result of a job
  // waits for a free entry. Only a result of the remote can be dropped, because
  // the sideband can't stall, and each drop is reported as an overflow.
  localparam int FIFO_DEPTH = 8;
  typedef struct packed {
    logic [19:0] lane_pass;
    logic all_passed;
    logic [3:0] sequence_number;
    logic is_remote;
  } entry_t;
  entry_t expected_entries [FIFO_DEPTH];
  logic [2:0] read_index, write_index;
  logic [3:0] expected_level, next_sequence_number;
  wire selected_side_abort = swActive ? sw_abort : hw_abort;
  wire job_result_pushed =
    result_accepted && sw_jobBusy && !selected_side_abort;
  wire fifo_full = expected_level == 4'(FIFO_DEPTH);
  wire entry_pushed =
    job_result_pushed || remote_result_accepted && !fifo_full;
  wire entry_popped = sw_result_valid && sw_result_ready ||
                      hw_result_valid && hw_result_ready;
  wire [19:0] pushed_lane_pass = remote_result_accepted ?
    {3'b111, phyTrainIo_remoteResult_bits_validPass,
     remote_result_lane_pass} :
    {3'b111, phyTrainIo_result_bits_validPass, local_result_lane_pass};

  // Combined bit requires that Valid and all Lanes in use passed. Both dies
  // ignore the reported result of a disabled Lane. A test that compares all
  // Lanes together passes if their total error count is within the threshold,
  // independent of the result of each Lane.
  wire [15:0] pushed_lanes_used =
    remote_result_accepted ? phyTrainIo_remoteResult_bits_used
                           : phyTrainIo_result_bits_used;
  wire pushed_is_cumulative = remote_result_accepted ?
    phyTrainIo_remoteResult_bits_cumulative_valid :
    phyTrainIo_result_bits_cumulative_valid;
  wire pushed_cumulative_pass =
    remote_result_accepted ? phyTrainIo_remoteResult_bits_cumulative_bits
                           : phyTrainIo_result_bits_cumulative_bits;
  logic pushed_all_passed;
  always_comb begin
    pushed_all_passed = pushed_lanes_used != '0 && pushed_lane_pass[16];
    if (pushed_is_cumulative) begin
      pushed_all_passed &= pushed_cumulative_pass;
    end else begin
      for (int i = 0; i < 16; i++) begin
        if (pushed_lanes_used[i] && !pushed_lane_pass[i]) begin
          pushed_all_passed = 1'b0;
        end
      end
    end
  end
  entry_t pushed_entry;
  assign pushed_entry = '{lane_pass: pushed_lane_pass,
                          all_passed: pushed_all_passed,
                          sequence_number: next_sequence_number,
                          is_remote: remote_result_accepted};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      expected_level <= '0;
      next_sequence_number <= '0;
      read_index <= '0;
      write_index <= '0;
    end else begin
      if (entry_pushed) expected_entries[write_index] <= pushed_entry;
      if (entry_pushed) write_index <= write_index + 3'd1;
      if (entry_popped) read_index <= read_index + 3'd1;
      expected_level <= expected_level + 4'(entry_pushed) - 4'(entry_popped);
      if (entry_pushed) next_sequence_number <= next_sequence_number + 4'd1;
    end
  end
  entry_t software_head, hardware_head;
  assign software_head = '{lane_pass: sw_result_bits_passVec,
                           all_passed: sw_result_bits_aggregatePass,
                           sequence_number: sw_result_bits_seq,
                           is_remote: sw_result_bits_isRemote};
  assign hardware_head = '{lane_pass: hw_result_bits_passVec,
                           all_passed: hw_result_bits_aggregatePass,
                           sequence_number: hw_result_bits_seq,
                           is_remote: hw_result_bits_isRemote};

  assert_trainer_fifo_results_in_order: assert property (
      (sw_result_valid == (software_selected && expected_level != '0)) &&
      (hw_result_valid == (!software_selected && expected_level != '0)) &&
      (sw_result_valid -> software_head == expected_entries[read_index]) &&
      (hw_result_valid -> hardware_head == expected_entries[read_index])
  );

  assert_trainer_fifo_level_correct: assert property (
      sw_fifoLevel == expected_level && hw_fifoLevel == expected_level
  );

  assert_trainer_fifo_overflow_reported: assert property (
      sw_overflow == (remote_result_accepted && fifo_full) &&
      hw_overflow == (remote_result_accepted && fifo_full)
  );

  assert_trainer_fifo_one_push_per_cycle: assert property (
      !(job_result_pushed && remote_result_accepted)
  );

  cover_trainer_fifo_overflow: cover property (
      software_selected && sw_overflow
  );

  cover_trainer_half_width_passes: cover property (
      entry_pushed && pushed_lanes_used == 16'h00FF &&
      pushed_lane_pass[15:0] == 16'h00FF && pushed_all_passed
  );

  cover_trainer_half_width_fails_on_one_lane: cover property (
      entry_pushed && pushed_lanes_used == 16'h00FF && pushed_lane_pass[16] &&
      !pushed_all_passed
  );

  cover_trainer_cumulative_fail_while_lanes_pass: cover property (
      entry_pushed && pushed_is_cumulative && pushed_lanes_used == '1 &&
      pushed_lane_pass[16:0] == '1 && !pushed_all_passed
  );

  cover_trainer_sequence_number_wraps: cover property (
      sw_result_valid && sw_result_ready && sw_result_bits_seq == 4'hF
  );

  cover_trainer_remote_then_local_result: cover property (
      sw_result_valid && sw_result_bits_isRemote ##[1:$]
      sw_result_valid && !sw_result_bits_isRemote
  );

endmodule

bind TrainerView trainer_fv u_fv (
  .local_result_lane_pass(
    {phyTrainIo_result_bits_pass_15, phyTrainIo_result_bits_pass_14,
    phyTrainIo_result_bits_pass_13, phyTrainIo_result_bits_pass_12,
    phyTrainIo_result_bits_pass_11, phyTrainIo_result_bits_pass_10,
    phyTrainIo_result_bits_pass_9, phyTrainIo_result_bits_pass_8,
    phyTrainIo_result_bits_pass_7, phyTrainIo_result_bits_pass_6,
    phyTrainIo_result_bits_pass_5, phyTrainIo_result_bits_pass_4,
    phyTrainIo_result_bits_pass_3, phyTrainIo_result_bits_pass_2,
    phyTrainIo_result_bits_pass_1, phyTrainIo_result_bits_pass_0}),
  .remote_result_lane_pass(
    {phyTrainIo_remoteResult_bits_pass_15,
    phyTrainIo_remoteResult_bits_pass_14,
    phyTrainIo_remoteResult_bits_pass_13,
    phyTrainIo_remoteResult_bits_pass_12,
    phyTrainIo_remoteResult_bits_pass_11,
    phyTrainIo_remoteResult_bits_pass_10, phyTrainIo_remoteResult_bits_pass_9,
    phyTrainIo_remoteResult_bits_pass_8, phyTrainIo_remoteResult_bits_pass_7,
    phyTrainIo_remoteResult_bits_pass_6, phyTrainIo_remoteResult_bits_pass_5,
    phyTrainIo_remoteResult_bits_pass_4, phyTrainIo_remoteResult_bits_pass_3,
    phyTrainIo_remoteResult_bits_pass_2, phyTrainIo_remoteResult_bits_pass_1,
    phyTrainIo_remoteResult_bits_pass_0}),
  .*);
