// Checks the Trainer against what each link training step asks of it. The LTSM,
// software and the tuner are free inputs, held only to TrainerIntf_props.

module Trainer_checker (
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
  input logic [15:0] res_pass,
  input logic phyTrainIo_result_bits_validPass,
  input logic [15:0] rem_pass,
  input logic phyTrainIo_remoteResult_bits_validPass,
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
  input logic hw_overflow
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // ==========================================================================
  // States
  // ==========================================================================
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
  localparam logic [1:0] PH_LEFT = 2'd1, PH_RIGHT = 2'd2;
  localparam logic TO_TX_REQUESTER = 1'b0, TO_RX_RESPONDER = 1'b1;
  localparam logic REPEAT = 1'b0, FINISH = 1'b1;

  logic [4:0] state;
  assign state = phyTrainIo_ltsmState;

  // LINKSPEED's test is MBTrainSM's own, so it is not one of these
  function automatic logic rx_init(logic [4:0] s);
    return s inside {S_VALVREF, S_DATAVREF, S_VALTRAINVREF, S_DATATRAINVREF,
                     S_RXDESKEW};
  endfunction
  function automatic logic tx_init(logic [4:0] s);
    return s inside {S_VALTRAINCENTER, S_DATATRAINCENTER1,
                     S_DATATRAINCENTER2};
  endfunction
  function automatic logic op_state(logic [4:0] s);
    return rx_init(s) || tx_init(s);
  endfunction

  logic [4:0] prev_state;
  always_ff @(posedge clk or posedge rst)
    if (rst) prev_state <= S_RESET;
    else prev_state <= state;

  logic entered;
  assign entered = state != prev_state;

  // ==========================================================================
  // Handshakes
  // ==========================================================================
  logic action_fire, run_fire, finish_fire, result_fire, remote_fire;
  assign action_fire = phyTrainIo_action_valid && phyTrainIo_action_ready;
  assign run_fire = action_fire && phyTrainIo_action_bits_kind == RUN_TEST;
  assign finish_fire =
    action_fire && phyTrainIo_action_bits_kind == FINISH_STATE;
  assign result_fire = phyTrainIo_result_valid && phyTrainIo_result_ready;
  assign remote_fire =
    phyTrainIo_remoteResult_valid && phyTrainIo_remoteResult_ready;

  logic decision_fire, tx_decision_fire, rx_decision_fire;
  assign decision_fire =
    phyTrainIo_eyeDecision_valid && phyTrainIo_eyeDecision_ready;
  assign tx_decision_fire = decision_fire &&
    phyTrainIo_eyeDecision_bits_target == TO_TX_REQUESTER;
  assign rx_decision_fire = decision_fire &&
    phyTrainIo_eyeDecision_bits_target == TO_RX_RESPONDER;

  // A request is new on its first cycle, and it is answered by done
  logic phase_open;
  logic phase_req_fire, phase_done_fire;
  assign phase_req_fire = phyTrainIo_txClockPhase_req_valid && !phase_open;
  assign phase_done_fire = phyTrainIo_txClockPhase_done;

  // Software completes a calibration, and the hardware default at once
  logic sw_mode;
  logic cal_completed;
  assign cal_completed = sw_calPending && (sw_calDone || !sw_mode);

  // ==========================================================================
  // What has happened since we entered this state, up to the previous cycle
  // ==========================================================================
  logic finished_q, cal_done_q, rx_start_q, init_done_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      finished_q <= 1'b0;
      cal_done_q <= 1'b0;
      rx_start_q <= 1'b0;
      init_done_q <= 1'b0;
    end else begin
      finished_q <= (!entered && finished_q) || finish_fire;
      cal_done_q <= (!entered && cal_done_q) || cal_completed;
      rx_start_q <= (!entered && rx_start_q) || phyTrainIo_rxClkCalStart;
      init_done_q <= (!entered && init_done_q) || phyTrainIo_mbInitCalDone;
    end

  logic finished, cal_done, rx_started;
  assign finished = !entered && finished_q;
  assign cal_done = !entered && cal_done_q;
  assign rx_started = !entered && rx_start_q;

  // Our own test, from the RunTest to its result
  logic run_open, run_sweep;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      run_open <= 1'b0;
      run_sweep <= 1'b0;
    end else if (entered) begin
      run_open <= 1'b0;
    end else if (run_fire) begin
      run_open <= 1'b1;
      run_sweep <= phyTrainIo_action_bits_testKind == EYE_SWEEP;
    end else if (result_fire) begin
      run_open <= 1'b0;
    end

  // Our Tx eye sweep result waits on a repeat or finish
  logic tx_owed;
  always_ff @(posedge clk or posedge rst)
    if (rst) tx_owed <= 1'b0;
    else if (entered) tx_owed <= 1'b0;
    else if (result_fire && run_sweep && tx_init(state)) tx_owed <= 1'b1;
    else if (tx_decision_fire) tx_owed <= 1'b0;

  // The side that tunes is the one software picked when the LTSM was last
  // in RESET, so every exchange starts and ends on one side
  always_ff @(posedge clk or posedge rst)
    if (rst) sw_mode <= 1'b0;
    else if (state == S_RESET) sw_mode <= swJobsEn;

  // So is whether the hardware side may train above 4 GT/s
  logic hw_full_rate;
  always_ff @(posedge clk or posedge rst)
    if (rst) hw_full_rate <= 1'b0;
    else if (state == S_RESET) hw_full_rate <= hwFullRate;

  // Cycles since the sub-state was entered, saturating
  logic [1:0] in_state;
  always_ff @(posedge clk or posedge rst)
    if (rst) in_state <= '0;
    else if (entered) in_state <= '0;
    else if (in_state != '1) in_state <= in_state + 2'd1;

  // Cycles since the sub-state was entered and nothing waited, saturating
  logic [1:0] hw_quiet;
  always_ff @(posedge clk or posedge rst)
    if (rst) hw_quiet <= '0;
    else if (entered || peer_owed || phase_open) hw_quiet <= '0;
    else if (hw_quiet != '1) hw_quiet <= hw_quiet + 2'd1;

  // Software leaves at the watermark when it asked to
  logic watermarked;
  assign watermarked = autoFinishEn &&
    phyTrainIo_residencyLeft < finishWatermark;

  // Software's first answer to the remote's sweep result, finish or repeat.
  // Both at once is no answer.
  logic peer_owed, peer_fin, peer_rep, peer_cmd;
  assign peer_cmd = peer_fin || peer_rep;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      peer_fin <= 1'b0;
      peer_rep <= 1'b0;
    end else if (!op_state(state) || rx_decision_fire) begin
      peer_fin <= 1'b0;
      peer_rep <= 1'b0;
    end else if (peer_owed && !peer_cmd &&
                 (sw_finish != sw_repeat)) begin
      peer_fin <= sw_finish;
      peer_rep <= sw_repeat;
    end

  // A remote Rx sweep result also waits on an answer
  always_ff @(posedge clk or posedge rst)
    if (rst) peer_owed <= 1'b0;
    else if (!op_state(state)) peer_owed <= 1'b0;
    else if (remote_fire) peer_owed <= 1'b1;
    else if (rx_decision_fire) peer_owed <= 1'b0;

  // A phase request the Rx point test responder is waiting on, how long it
  // has waited, and whether software has answered it
  logic [8:0] phase_wait;
  logic phase_sw_ans;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      phase_open <= 1'b0;
      phase_wait <= '0;
      phase_sw_ans <= 1'b0;
    end else if (!op_state(state)) begin
      phase_open <= 1'b0;
      phase_wait <= '0;
      phase_sw_ans <= 1'b0;
    end else if (phase_req_fire) begin
      phase_open <= 1'b1;
      phase_wait <= '0;
      phase_sw_ans <= 1'b0;
    end else if (phase_done_fire) begin
      phase_open <= 1'b0;
      phase_sw_ans <= 1'b0;
    end else if (phase_open) begin
      if (phase_wait != '1) phase_wait <= phase_wait + 9'd1;
      if (sw_phaseDone) phase_sw_ans <= 1'b1;
    end

  // The request is still waiting, before the cycle done answers it
  wire phase_waiting = phase_open && !phase_done_fire;

  // ==========================================================================
  // What the LTSM owes, which link_training_sm proves
  // ==========================================================================
  TrainerIntf_props #(.LTSM_IS_DUT(1'b0)) u_ltsm (
    .clk, .rst, .in_part(1'b1), .state,
    .action_valid(phyTrainIo_action_valid),
    .action_ready(phyTrainIo_action_ready),
    .action_kind(phyTrainIo_action_bits_kind),
    .action_test(phyTrainIo_action_bits_testKind),
    .result_valid(phyTrainIo_result_valid),
    .result_ready(phyTrainIo_result_ready),
    .init_cal_done(phyTrainIo_mbInitCalDone),
    .tx_dec_fire(tx_decision_fire),
    .tx_dec_finish(phyTrainIo_eyeDecision_bits_kind),
    .eng_start(1'b0), .eng_done(1'b0), .eng_sweep(1'b0), .eng_res(1'b0));

  // ==========================================================================
  // Calibration
  // ==========================================================================
  // The hardware default calibrates nothing, so it answers at once
  assert_trn_cal_hw: assert property (
    sw_calPending && !sw_mode |=> !sw_calPending);
  // MBINIT.CAL is done only after a calibration completes in it
  assert_trn_init_done: assert property (
    phyTrainIo_mbInitCalDone && state == S_MBINIT_CAL |-> cal_done);
  // The TXSELFCAL and RXCLKCAL Done req waits on the calibration
  assert_trn_cal_finish: assert property (
    finish_fire && state inside {S_TXSELFCAL, S_RXCLKCAL} |-> cal_done);
  // RXCLKCAL calibrates only once the remote's forwarded clock runs
  assert_trn_rxclk_after_start: assert property (
    sw_calPending && state == S_RXCLKCAL |-> rx_started);

  // ==========================================================================
  // Operations
  // ==========================================================================
  // A test runs only in a step that has one, never in a calibration state
  assert_trn_run_state: assert property (run_fire |-> op_state(state));
  // The hardware default skips every operation, which the spec allows, so it
  // runs no test
  assert_trn_hw_no_run: assert property (
    phyTrainIo_action_valid && phyTrainIo_action_bits_kind == RUN_TEST |->
      sw_mode);
  // Software's finish and abort reach only software's side
  assert_trn_hw_refused: assert property (
    (sw_finish || sw_abort) && !sw_mode |->
      sw_refused);
  // and finishes each step with an operation at once, once no phase request
  // or remote sweep is waiting
  assert_trn_hw_finish: assert property (
    !sw_mode && op_state(state) && !entered && !finished &&
      hw_quiet == 2'd3 && !phase_open |->
      phyTrainIo_action_valid && phyTrainIo_action_bits_kind == FINISH_STATE);
  // A result is refused only for a phase apply, a remote capture or software
  assert_trn_result_taken: assert property (
    phyTrainIo_result_valid && !sw_jobBusy && !phase_open &&
      !phyTrainIo_remoteResult_valid |-> phyTrainIo_result_ready);
  // Our eye sweep gets its decision while the remote's is not pending
  assert_trn_tx_answer: assert property (
    tx_owed && !peer_owed |-> phyTrainIo_eyeDecision_valid &&
      phyTrainIo_eyeDecision_bits_target == TO_TX_REQUESTER);
  // It gets a decision at no other time
  assert_trn_tx_owed: assert property (
    phyTrainIo_eyeDecision_valid &&
      phyTrainIo_eyeDecision_bits_target == TO_TX_REQUESTER |-> tx_owed);
  // In hardware mode the remote's sweep result is answered from the cycle
  // after it is taken
  assert_trn_peer_answer: assert property (
    peer_owed && $past(peer_owed) && !sw_mode |->
      phyTrainIo_eyeDecision_valid &&
      phyTrainIo_eyeDecision_bits_target == TO_RX_RESPONDER);
  // In software mode it waits for software's command, or the watermark
  assert_trn_peer_sw_wait: assert property (
    rx_decision_fire && sw_mode |-> peer_cmd || watermarked);
  // and is what software asked for, Finish at the watermark
  assert_trn_peer_kind: assert property (
    rx_decision_fire && sw_mode |->
      phyTrainIo_eyeDecision_bits_kind == (peer_rep ? REPEAT : FINISH));
  // Only software's side takes jobs
  assert_trn_job_sw: assert property (
    sw_job_valid && sw_job_ready |-> sw_mode);
  // A job names the sub-state it is for, since the LTSM can move on alone.
  // One for another is refused, and the test a job starts is the one it
  // asked for, at the clock phase it asked for.
  logic job_q_kind;
  logic [1:0] job_q_phase;
  wire job_take = sw_job_valid && sw_job_ready;
  always_ff @(posedge clk)
    if (job_take && sw_job_bits_substate == state) begin
      job_q_kind <= sw_job_bits_testKind;
      job_q_phase <= sw_job_bits_clockPhase;
    end
  assert_trn_job_stale: assert property (
    job_take && sw_job_bits_substate != state |-> sw_refused);
  assert_trn_job_action: assert property (
    run_fire |-> phyTrainIo_action_bits_testKind == job_q_kind &&
                 phyTrainIo_action_bits_clockPhase == job_q_phase);
  cover_trn_job_phase: cover property (
    run_fire && phyTrainIo_action_bits_clockPhase != 2'd0);
  // A repeat with no sweep waiting, or with a finish, is refused
  assert_trn_peer_refused: assert property (
    sw_repeat && (!peer_owed || sw_finish) |->
      sw_refused);
  // It is answered at no other time
  assert_trn_peer_owed: assert property (
    phyTrainIo_eyeDecision_valid &&
      phyTrainIo_eyeDecision_bits_target == TO_RX_RESPONDER |-> peer_owed);
  // Software sweeps on and then finishes
  cover_trn_peer_repeat: cover property (
    rx_decision_fire && sw_mode &&
      phyTrainIo_eyeDecision_bits_kind == REPEAT
    ##[1:$] rx_decision_fire &&
      phyTrainIo_eyeDecision_bits_kind == FINISH);
  // The next remote result waits for that answer
  assert_trn_peer_one: assert property (
    peer_owed |-> !phyTrainIo_remoteResult_ready);

  // ==========================================================================
  // Giving up on training
  // ==========================================================================
  // Only MBINIT and MBTRAIN can end in a failure the tuner reports
  wire training = state inside {[S_MBINIT_PARAM:S_REPAIR]};
  wire fail_ok = sw_fail && sw_mode && training;

  // A fail taken stays until training is over, so a pause only delays it
  logic fail_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) fail_q <= 1'b0;
    else fail_q <= (fail_q || fail_ok) && training;

  // Software's fail reaches the LTSM at once
  assert_trn_fail_taken: assert property (fail_ok |-> phyTrainIo_fail);
  // and is held until training is over
  assert_trn_fail_kept: assert property (
    fail_q && training |-> phyTrainIo_fail);
  // The LTSM sees a fail only from software's side, in training
  assert_trn_fail_only: assert property (
    phyTrainIo_fail |-> training && (fail_q || fail_ok));
  // A fail software's side cannot act on is refused
  assert_trn_fail_refused: assert property (
    sw_fail && !fail_ok |-> sw_refused);
  cover_trn_fail_kept: cover property (
    fail_ok ##1 phyTrainIo_fail && !sw_fail);

  // The hardware tuner trains only at 4 GT/s, so the LTSM advertises no
  // more while it is the side picked in RESET, unless software said in
  // RESET that it may train at every rate
  assert_trn_rate_cap: assert property (
    phyTrainIo_cap4GT == (!sw_mode && !hw_full_rate));
  cover_trn_hw_full_rate: cover property (!sw_mode && !phyTrainIo_cap4GT);

  // ==========================================================================
  // Clock phase for the remote's Rx point test
  // ==========================================================================
  // done answers only an open request
  assert_trn_phase_done: assert property (
    phyTrainIo_txClockPhase_done |-> phase_open);
  // The tuner owns the phase. The hardware default keeps the reset codes,
  // so it answers at once.
  assert_trn_phase_hw: assert property (
    phase_open && !sw_mode |-> phase_wait <= 9'd1);
  // Software sees the request, and the responder waits for its answer
  assert_trn_phase_shown: assert property (
    phase_waiting |-> sw_phaseReq_valid &&
      sw_phaseReq_bits == phyTrainIo_txClockPhase_req_bits);
  assert_trn_phase_shown_only: assert property (
    sw_phaseReq_valid |-> phase_waiting);
  assert_trn_phase_sw_wait: assert property (
    phase_done_fire && sw_mode |-> phase_sw_ans);
  // and answers next cycle, unless the step was abandoned
  assert_trn_phase_sw_done: assert property (
    phase_waiting && sw_mode && sw_phaseDone && op_state(state) |=>
      phase_done_fire);
  // An answer with no request waiting, or from the hardware side, is refused
  assert_trn_phase_refused: assert property (
    sw_phaseDone && !(phase_waiting && sw_mode) |->
      sw_refused);
  // The remote's Rx eye sweep gets the edges software set, and 0 and 0 from
  // the hardware default, which learns none
  assert_trn_edges: assert property (
    {phyTrainIo_eyeEdges_right, phyTrainIo_eyeEdges_left} ==
      (sw_mode ? {sw_ourEdges_right, sw_ourEdges_left} : 16'h0));
  // The holds reach software as they are
  assert_trn_holds_shown: assert property (
    sw_txHold == phyTrainIo_txHold &&
      sw_rxHold == phyTrainIo_rxHold);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // MBINIT.CAL completes
  cover_trn_init_done: cover property (phyTrainIo_mbInitCalDone);
  // TXSELFCAL completes
  cover_trn_txselfcal_done: cover property (
    finish_fire && state == S_TXSELFCAL);
  // RXCLKCAL completes
  cover_trn_rxclkcal_done: cover property (
    finish_fire && state == S_RXCLKCAL);
  // The hardware default ends a step
  cover_trn_hw_step: cover property (
    !sw_mode && finish_fire && state == S_VALTRAINCENTER);
  // A software job runs and the step ends
  cover_trn_sw_step: cover property (
    result_fire && sw_jobBusy && state == S_VALTRAINCENTER
      ##[1:$] finish_fire);
  // Our sweep is decided
  cover_trn_tx_decision: cover property (tx_decision_fire);
  // The remote's sweep is answered
  cover_trn_rx_decision: cover property (rx_decision_fire);
  // A software sweep is aborted and still gets its decision
  cover_trn_abort_sweep: cover property (
    run_open && run_sweep && sw_abort ##[1:$] tx_decision_fire);
  // A default result is taken with the result FIFO full
  cover_trn_full_fifo: cover property (
    result_fire && !sw_jobBusy && sw_fifoLevel == 4'd8);
  // Software answers a Left phase
  cover_trn_phase_left: cover property (
    phase_req_fire && phyTrainIo_txClockPhase_req_bits == PH_LEFT &&
      sw_mode ##[1:$] phase_done_fire);
  // A phase apply is abandoned in error, and the next one goes through
  cover_trn_phase_again: cover property (
    phase_open ##1 state == S_TRAINERROR ##[1:$] phase_done_fire);

  // ==========================================================================
  // The tuner port
  // ==========================================================================
  // Each side is told whether it was picked
  assert_trn_active: assert property (
    swActive == sw_mode && sw_active == sw_mode && hw_active == !sw_mode);
  // Only the picked side reads the results
  assert_trn_result_sw: assert property (sw_result_valid |-> sw_mode);
  assert_trn_result_hw: assert property (hw_result_valid |-> !sw_mode);
  // The side not picked is told no
  assert_trn_hw_idle_refused: assert property (
    sw_mode && hw_finish |-> hw_refused);
  // The remote's sweep shows as waiting until the tuner's first answer
  assert_trn_sweep_waiting: assert property (
    sw_mode |-> sw_sweepWaiting == (peer_owed && !peer_cmd));
  cover_trn_sweep_waiting: cover property (sw_mode && sw_sweepWaiting);

  // What the remote reported, from its message to the next RESET. The swing
  // outlives RESET, as only the next MBINIT.PARAM replaces it.
  logic [15:0] edges_q;
  logic edges_seen, swing_seen;
  logic [4:0] swing_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      edges_q <= '0;
      edges_seen <= 1'b0;
      swing_q <= '0;
      swing_seen <= 1'b0;
    end else begin
      if (remote_edges_valid) begin
        edges_q <= {remote_edges_bits_right, remote_edges_bits_left};
        edges_seen <= 1'b1;
      end
      if (state == S_RESET) edges_seen <= 1'b0;
      if (remote_swing_valid) begin
        swing_q <= remote_swing_bits;
        swing_seen <= 1'b1;
      end
    end
  assert_trn_remote_edges: assert property (
    sw_remoteEdges_valid == edges_seen && (!edges_seen ||
      {sw_remoteEdges_bits_right, sw_remoteEdges_bits_left} == edges_q));
  assert_trn_remote_swing: assert property (
    sw_remoteSwing_valid == swing_seen &&
      (!swing_seen || sw_remoteSwing_bits == swing_q));
  cover_trn_remote_edges_cleared: cover property (
    sw_remoteEdges_valid ##[1:$] !sw_remoteEdges_valid);

  // ==========================================================================
  // The result FIFO
  // ==========================================================================
  // Each kept result reaches the picked side once and in order. It has a slot
  // per data Lane, Valid, then Track and the clock Lanes, which the tests never
  // fail, plus their AND, whether the remote sent it, and a sequence number
  // counting the results kept. A job's result waits for room, so only the
  // remote's, which the sideband cannot hold, is ever dropped, and the drop is
  // flagged.
  localparam int DEPTH = 8;
  typedef struct packed {
    logic [19:0] pass;
    logic agg;
    logic [3:0] seq;
    logic remote;
  } entry_t;
  entry_t q [DEPTH];
  logic [3:0] lvl, seq_n;
  wire abort_now = swActive ? sw_abort : hw_abort;
  wire job_push = result_fire && sw_jobBusy && !abort_now;
  wire full = lvl == 4'(DEPTH);
  wire push = job_push || remote_fire && !full;
  wire pop = sw_result_valid && sw_result_ready ||
             hw_result_valid && hw_result_ready;
  wire [19:0] push_pass = remote_fire ?
    {3'b111, phyTrainIo_remoteResult_bits_validPass, rem_pass} :
    {3'b111, phyTrainIo_result_bits_validPass, res_pass};
  entry_t push_e;
  assign push_e = '{pass: push_pass, agg: &push_pass, seq: seq_n,
                    remote: remote_fire};
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      lvl <= '0;
      seq_n <= '0;
    end else begin
      for (int i = 0; i < DEPTH - 1; i++)
        if (pop) q[i] <= q[i + 1];
      if (push) q[pop ? lvl - 4'd1 : lvl] <= push_e;
      lvl <= lvl + 4'(push) - 4'(pop);
      if (push) seq_n <= seq_n + 4'd1;
    end
  entry_t head_sw, head_hw;
  assign head_sw = '{pass: sw_result_bits_passVec,
                     agg: sw_result_bits_aggregatePass,
                     seq: sw_result_bits_seq,
                     remote: sw_result_bits_isRemote};
  assign head_hw = '{pass: hw_result_bits_passVec,
                     agg: hw_result_bits_aggregatePass,
                     seq: hw_result_bits_seq,
                     remote: hw_result_bits_isRemote};
  assert_trn_fifo_order: assert property (
    (sw_result_valid == (sw_mode && lvl != '0)) &&
    (hw_result_valid == (!sw_mode && lvl != '0)) &&
    (sw_result_valid -> head_sw == q[0]) &&
    (hw_result_valid -> head_hw == q[0]));
  assert_trn_fifo_level: assert property (
    sw_fifoLevel == lvl && hw_fifoLevel == lvl);
  assert_trn_fifo_overflow: assert property (
    sw_overflow == (remote_fire && full) &&
    hw_overflow == (remote_fire && full));
  // A job's result never meets a remote capture
  assert_trn_fifo_one_push: assert property (!(job_push && remote_fire));
  cover_trn_fifo_overflow: cover property (sw_mode && sw_overflow);
  cover_trn_fifo_wrap: cover property (
    sw_result_valid && sw_result_ready && sw_result_bits_seq == 4'hF);
  cover_trn_fifo_both: cover property (
    sw_result_valid && sw_result_bits_isRemote ##[1:$]
    sw_result_valid && !sw_result_bits_isRemote);

endmodule

bind TrainerView Trainer_checker u_checker (
  .res_pass(
    {phyTrainIo_result_bits_pass_15, phyTrainIo_result_bits_pass_14,
    phyTrainIo_result_bits_pass_13, phyTrainIo_result_bits_pass_12,
    phyTrainIo_result_bits_pass_11, phyTrainIo_result_bits_pass_10,
    phyTrainIo_result_bits_pass_9, phyTrainIo_result_bits_pass_8,
    phyTrainIo_result_bits_pass_7, phyTrainIo_result_bits_pass_6,
    phyTrainIo_result_bits_pass_5, phyTrainIo_result_bits_pass_4,
    phyTrainIo_result_bits_pass_3, phyTrainIo_result_bits_pass_2,
    phyTrainIo_result_bits_pass_1, phyTrainIo_result_bits_pass_0}),
  .rem_pass(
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
