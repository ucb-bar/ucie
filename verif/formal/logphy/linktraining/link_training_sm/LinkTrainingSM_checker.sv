// Checks LinkTrainingSM against the link training state machine. MBINIT,
// MBTRAIN and the D2C engines are left out and act as free event sources.

module LinkTrainingSM_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic pwrGood,
  input logic swStartLinkTraining,
  input logic remoteRxTerminated,
  input logic [3:0] rdi_plStateSts,
  input logic [3:0] rdi_lpStateReq,
  input logic rdi_doRdiBringup,
  input logic [3:0] ltState,
  input logic trainingTimedout,
  input logic fatalTrainingError,
  input logic forceRdiLinkError,
  input logic doLaneReversal,
  input logic negotiatedBy8,
  input logic [2:0] localTxFunctionalLanes,
  input logic [2:0] remoteTxFunctionalLanes,
  input logic [15:0] stuckAtLaneMask,
  input logic widthWrite_txValid,
  input logic widthWrite_rxValid,
  input logic widthReset,
  input logic [2:0] initWidthCode,
  input logic negotiatedPhyParamSettings_valid,
  input logic negotiatedPhyParamSettings_bits_clockMode,
  input logic negotiatedPhyParamSettings_bits_clockPhase,
  input logic scramblerReset,
  input logic recalInProgress,
  input logic sbCtrlIo_rxEn,
  input logic sbCtrlIo_allPacketsSent,
  input logic mbCtrlIo_txDataEn_0,
  input logic mbCtrlIo_txDataEn_1,
  input logic mbCtrlIo_txDataEn_2,
  input logic mbCtrlIo_txDataEn_3,
  input logic mbCtrlIo_txDataEn_4,
  input logic mbCtrlIo_txDataEn_5,
  input logic mbCtrlIo_txDataEn_6,
  input logic mbCtrlIo_txDataEn_7,
  input logic mbCtrlIo_txDataEn_8,
  input logic mbCtrlIo_txDataEn_9,
  input logic mbCtrlIo_txDataEn_10,
  input logic mbCtrlIo_txDataEn_11,
  input logic mbCtrlIo_txDataEn_12,
  input logic mbCtrlIo_txDataEn_13,
  input logic mbCtrlIo_txDataEn_14,
  input logic mbCtrlIo_txDataEn_15,
  input logic mbCtrlIo_txClkEn,
  input logic mbCtrlIo_txClkHeldLow,
  input logic rxClkCalSendFwClkPattern,
  input logic rxClkCalSendTrkPattern,
  input logic mbCtrlIo_txValidEn,
  input logic mbCtrlIo_txTrackEn,
  input logic mbCtrlIo_txTrackPattern,
  input logic mbCtrlIo_txTrackLevel,
  input logic phyCtrlIo_pllLock,
  input logic [3:0] phyCtrlIo_freqSel,
  input logic sbLaneIo_rx_valid,
  input logic [127:0] sbLaneIo_rx_bits_data,
  input logic sbLaneIo_rx_ready,
  input logic sbLaneIo_tx_valid,
  input logic sbinit_start,
  input logic sbinit_done,
  input logic mbinit_start,
  input logic mbinit_done,
  input logic mbinit_error,
  input logic mbinit_step,
  input logic mbinit_stall,
  input logic mbinit_paused,
  input logic [2:0] mbinit_state,
  input logic mbinit_interop_fail,
  input logic mbinit_reversal,
  input logic mbinit_width_valid,
  input logic mbinit_negotiated,
  input logic [15:0] mbinit_negotiated_bits,
  input logic mbinit_adv_phase,
  input logic mbtrain_start,
  input logic mbtrain_done,
  input logic mbtrain_error,
  input logic mbtrain_step,
  input logic mbtrain_stall,
  input logic mbtrain_paused,
  input logic [3:0] mbtrain_state,
  input logic mbtrain_goto_valid,
  input logic [1:0] mbtrain_goto,
  input logic mbtrain_clear_retrain,
  input logic mbtrain_tx_width,
  input logic mbtrain_rx_width,
  input logic mbtrain_freq_valid,
  input logic mbtrain_pause,
  input logic mbtrain_resume,
  input logic [2:0] mbtrain_local,
  input logic [2:0] mbtrain_remote,
  input logic [2:0] mbtrain_new_local,
  input logic [2:0] mbtrain_new_remote,
  input logic [2:0] mbtrain_rate,
  input logic mbtrain_by8,
  input logic mbtrain_req_rx,
  input logic mbtrain_resp_rx,
  input logic mbtrain_req_tx_ready,
  input logic mbtrain_resp_tx_ready,
  input logic [7:0] d2c_tx_valid,
  input logic [7:0] d2c_rx_ready,
  input logic [7:0] d2c_start,
  input logic [7:0] d2c_using,
  input logic mbinit_pw_using,
  input logic mbinit_pr_using,
  // Each sideband client's claim, in the LTSM's order, and both halves of
  // MBInitSM and MBTrainSM
  input logic [15:0] sb_claims,
  input logic mbinit_req_rx_ready,
  input logic mbinit_rsp_rx_ready,
  input logic mbtrain_req_rx_ready,
  input logic mbtrain_rsp_rx_ready,
  input logic mbtrain_act_valid,
  input logic mbtrain_act_ready,
  input logic mbtrain_act_kind,
  input logic mbtrain_act_test,
  input logic mbtrain_res_valid,
  input logic mbtrain_res_ready,
  input logic [7:0] d2c_done,
  input logic [3:0] mbtrain_req_res,
  input logic [3:0] d2c_req_res,
  input logic txew_dec_valid,
  input logic txew_dec_ready,
  input logic txew_dec_bits,
  input logic phyTrainIo_action_bits_testKind,
  input logic phyTrainIo_eyeDecision_valid,
  input logic phyTrainIo_eyeDecision_ready,
  input logic phyTrainIo_eyeDecision_bits_target,
  input logic phyTrainIo_eyeDecision_bits_kind,
  input logic [3:0] mbtrain_req_start,
  input logic [3:0] mbtrain_req_done,
  input logic [3:0] mbtrain_rsp_start,
  input logic mbinit_d2c_req_start,
  input logic mbinit_d2c_req_done,
  input logic mbinit_d2c_rsp_start,
  input logic te_send_req,
  input logic te_req_done,
  input logic te_remote,
  input logic te_wake,
  input logic te_send_resp,
  input logic te_resp_done,
  input logic prt_start,
  input logic prt_done,
  input logic prt_req_rx_valid,
  input logic prt_rsp_rx_valid,
  input logic [2:0] prt_resolved,
  input logic phy_in_retrain,
  input logic sub_reset,
  input logic recal_in_active,
  input logic rq_in_active,
  input logic rq_tarr,
  input logic negotiatedPhyParamSettings_bits_txAdjRuntime,
  input logic phyTrainIo_fail,
  input logic [4:0] phyTrainIo_ltsmState,
  input logic phyTrainIo_action_valid,
  input logic phyTrainIo_action_ready,
  input logic phyTrainIo_action_bits_kind,
  input logic phyTrainIo_result_valid,
  input logic phyTrainIo_result_ready,
  input logic phyTrainIo_mbInitCalDone,
  input logic phyTrainIo_mbInitCalStart,
  input logic phyTrainIo_txSelfCalStart,
  input logic phyTrainIo_rxClkCalStart,
  input logic phyTrainIo_remoteResult_valid,
  input logic [23:0] residencyTimeout,
  input logic [23:0] phyTrainIo_residencyLeft,
  input logic localPhyParamSettings_valid,
  input logic [3:0] localPhyParamSettings_bits_maxDataRate,
  input logic [3:0] mbinit_loc_rate,
  input logic mbinit_loc_sfes,
  input logic [3:0] mbinit_neg_rate,
  input logic localPhyParamSettings_bits_sbFeatExt,
  input logic [4:0] localPhyParamSettings_bits_voltageSwing,
  input logic localPhyParamSettings_bits_clockMode,
  input logic localPhyParamSettings_bits_clockPhase,
  input logic localPhyParamSettings_bits_ucieSx8,
  input logic localPhyParamSettings_bits_txAdjRuntime,
  input logic [1:0] localPhyParamSettings_bits_moduleId,
  input logic mbtrain_sw_valid,
  input logic [2:0] mbtrain_sw_degrade,
  input logic [2:0] retrain_local_enc,
  input logic retrain_remote_valid,
  input logic [2:0] retrain_remote_enc,
  input logic [2:0] retrain_resolved,
  input logic mbinit_loc_valid,
  input logic [15:0] mbinit_loc_bits,
  input logic [2:0] mbinit_width_code,
  input logic pr_c0_valid,
  input logic [1:0] pr_c0_type,
  input logic pr_c0_aggregate,
  input logic pr_c0_consecutive,
  input logic pr_c1_valid,
  input logic [1:0] pr_c1_type,
  input logic pr_c1_aggregate,
  input logic pr_c1_consecutive,
  input logic pr_c2_valid,
  input logic [1:0] pr_c2_type,
  input logic pr_c2_aggregate,
  input logic pr_c2_consecutive,
  input logic pr_c3_valid,
  input logic [1:0] pr_c3_type,
  input logic pr_c3_aggregate,
  input logic pr_c3_consecutive,
  input logic pr_c4_valid,
  input logic [1:0] pr_c4_type,
  input logic pr_c4_aggregate,
  input logic pr_c4_consecutive,
  input logic pw_c0_valid,
  input logic pw_c0_req_ready,
  input logic pw_c1_valid,
  input logic pw_c1_req_ready,
  input logic pw_c2_valid,
  input logic pw_c2_req_ready,
  input logic pw_c3_valid,
  input logic pw_c3_req_ready,
  input logic pw_c4_valid,
  input logic pw_c4_req_ready,
  input logic pr_c0_req_ready,
  input logic pr_c0_resp_valid,
  input logic pr_c0_resp_ready,
  input logic pr_c1_req_ready,
  input logic pr_c1_resp_valid,
  input logic pr_c1_resp_ready,
  input logic pr_c2_req_ready,
  input logic pr_c2_resp_valid,
  input logic pr_c2_resp_ready,
  input logic pr_c3_req_ready,
  input logic pr_c3_resp_valid,
  input logic pr_c3_resp_ready,
  input logic pr_c4_req_ready,
  input logic pr_c4_resp_valid,
  input logic pr_c4_resp_ready,
  input logic patternReaderIo_req_valid,
  input logic [1:0] patternReaderIo_req_bits_patternType,
  input logic patternReaderIo_req_bits_comparisonMode,
  input logic patternReaderIo_req_bits_doConsecutiveCount,
  input logic patternWriterIo_req_valid,
  input logic patternWriterIo_req_ready,
  input logic patternWriterIo_resp_complete,
  input logic patternReaderIo_req_ready,
  input logic patternReaderIo_resp_valid,
  input logic patternReaderIo_resp_ready,
  input logic [2:0] mbinit_apply_tx,
  input logic [2:0] mbinit_apply_rx,
  input logic mbinit_neg_x8,
  input logic mbinit_pause,
  input logic mbinit_resume,
  input logic phyTrainIo_cap4GT,
  input logic phyTrainIo_txHold
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // LTSM state codes, in the order of the RTL's LTState enum
  localparam logic [3:0] LT_RESET = 4'd0, LT_SBINIT = 4'd1, LT_MBINIT = 4'd2,
                         LT_MBTRAIN = 4'd3, LT_LINKINIT = 4'd4,
                         LT_ACTIVE = 4'd5, LT_PHYRETRAIN = 4'd6,
                         LT_TRAINERROR = 4'd7, LT_L1_L2 = 4'd8;
  // Sub-state codes of MBInitSM and MBTrainSM, in RTL order
  localparam logic [2:0] MI_REVERSALMB = 3'd4, MI_LAST = 3'd6;
  localparam logic [3:0] MT_TOPHYRETRAIN = 4'd13, MT_TOLINKINIT = 4'd14;
  localparam logic [3:0] MT_RXCLKCAL = 4'd4;
  localparam logic [1:0] GO_SPEEDIDLE = 2'd0, GO_TXSELFCAL = 2'd1,
                         GO_REPAIR = 2'd2;
  // lp_state_req and pl_state_sts codes
  localparam logic [3:0] REQ_NOP = 4'b0000, REQ_ACTIVE = 4'b0001,
                         REQ_L1 = 4'b0100, REQ_L2 = 4'b1000,
                         REQ_LINKRESET = 4'b1001, REQ_RETRAIN = 4'b1011,
                         REQ_DISABLED = 4'b1100;
  localparam logic [3:0] STS_RESET = 4'b0000, STS_ACTIVE = 4'b0001,
                         STS_PMNAK = 4'b0011, STS_L1 = 4'b0100,
                         STS_L2 = 4'b1000, STS_LINKRESET = 4'b1001,
                         STS_LINKERROR = 4'b1010, STS_RETRAIN = 4'b1011,
                         STS_DISABLED = 4'b1100;
  // The SBINIT clock pattern word
  localparam logic [63:0] SBINIT_WORD = 64'h5555_5555_5555_5555;
  localparam int T = STATE_TIMEOUT;

  wire [3:0] st = ltState;
  wire [15:0] tx_data_en = {
    mbCtrlIo_txDataEn_15, mbCtrlIo_txDataEn_14, mbCtrlIo_txDataEn_13,
    mbCtrlIo_txDataEn_12, mbCtrlIo_txDataEn_11, mbCtrlIo_txDataEn_10,
    mbCtrlIo_txDataEn_9, mbCtrlIo_txDataEn_8, mbCtrlIo_txDataEn_7,
    mbCtrlIo_txDataEn_6, mbCtrlIo_txDataEn_5, mbCtrlIo_txDataEn_4,
    mbCtrlIo_txDataEn_3, mbCtrlIo_txDataEn_2, mbCtrlIo_txDataEn_1,
    mbCtrlIo_txDataEn_0};

  // States with an 8 ms timeout
  function automatic logic timed(logic [3:0] s);
    return s inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN, LT_LINKINIT,
                     LT_PHYRETRAIN};
  endfunction

  // Active, its PMNAK substate and Retrain, the states a Link is up in
  function automatic logic up(logic [3:0] sts);
    return sts inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN};
  endfunction

  function automatic logic down(logic [3:0] sts);
    return sts inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR};
  endfunction

  // Arcs of the link training state machine
  function automatic logic arc_ok(logic [3:0] a, logic [3:0] b);
    case (a)
      LT_RESET: return b == LT_SBINIT;
      LT_SBINIT: return b inside {LT_MBINIT, LT_TRAINERROR};
      LT_MBINIT: return b inside {LT_MBTRAIN, LT_TRAINERROR};
      LT_MBTRAIN: return b inside {LT_LINKINIT, LT_PHYRETRAIN, LT_TRAINERROR};
      LT_LINKINIT: return b inside {LT_ACTIVE, LT_TRAINERROR};
      LT_ACTIVE: return b inside {LT_PHYRETRAIN, LT_L1_L2, LT_TRAINERROR};
      LT_PHYRETRAIN: return b inside {LT_MBTRAIN, LT_TRAINERROR};
      LT_TRAINERROR: return b == LT_RESET;
      LT_L1_L2: return b inside {LT_MBTRAIN, LT_RESET, LT_TRAINERROR};
      default: return 1'b0;
    endcase
  endfunction

  // The MBTRAIN sub-state that each resolved retrain encoding names
  function automatic logic [1:0] goto_of(logic [2:0] e);
    case (e)
      3'b001: return GO_TXSELFCAL;
      3'b100: return GO_REPAIR;
      default: return GO_SPEEDIDLE;
    endcase
  endfunction

  // ==========================================================================
  // Model state
  // ==========================================================================
  logic first;
  logic [3:0] st_q;
  always_ff @(posedge clk) begin
    first <= rst;
    st_q <= rst ? LT_RESET : st;
  end
  wire moved = st != st_q;

  // The state timer. A move, a sub-state change or a Stall restarts it, and
  // a pause holds it.
  wire paused = mbinit_paused || mbtrain_paused;
  wire restart = (st == LT_MBINIT && (mbinit_step || mbinit_stall)) ||
              (st == LT_MBTRAIN && (mbtrain_step || mbtrain_stall));
  logic [7:0] state_timer;
  wire [7:0] state_time = moved ? 8'd0 : state_timer;
  always_ff @(posedge clk)
    if (rst || restart) state_timer <= '0;
    else if (timed(st) && !paused && state_time < T)
      state_timer <= state_time + 8'd1;
    else state_timer <= state_time;

  // The residency timeout software set, in cycles, where 0 means none. The
  // handshake keeps its own fixed timer.
  wire [7:0] tmo = residencyTimeout[7:0];
  wire tmo_hit = tmo != '0 && state_time >= tmo;

  // The TRAINERROR handshake timer, which no pause stops
  logic [7:0] te_time;
  always_ff @(posedge clk)
    if (rst || !te_send_req) te_time <= '0;
    else if (te_time <= T) te_time <= te_time + 8'd1;

  // Cycles already spent in RESET
  logic [7:0] reset_time;
  always_ff @(posedge clk)
    if (rst || st != LT_RESET) reset_time <= '0;
    else if (reset_time != 8'hFF) reset_time <= reset_time + 8'd1;

  // Training triggers. A Start write, the Adapter's NOP to Active in Reset,
  // or an SBINIT word from the remote while in RESET.
  logic sw_q;
  logic [3:0] lp_q;
  always_ff @(posedge clk) begin
    sw_q <= rst ? 1'b0 : swStartLinkTraining;
    lp_q <= rst ? REQ_NOP : rdi_lpStateReq;
  end
  wire sw_rise = swStartLinkTraining && !sw_q;
  wire trig = sw_rise ||
    (rdi_plStateSts == STS_RESET && lp_q == REQ_NOP &&
     rdi_lpStateReq == REQ_ACTIVE) ||
    (st == LT_RESET && sbLaneIo_rx_valid &&
     sbLaneIo_rx_bits_data[63:0] == SBINIT_WORD);
  wire reset_exit = st == LT_SBINIT && st_q == LT_RESET;

  // A trigger since the Link last came up, and RESET exits since the last
  // trigger
  logic armed;
  logic [3:0] tries;
  always_ff @(posedge clk)
    if (rst) begin
      armed <= 1'b0;
      tries <= '0;
    end else begin
      if (trig) armed <= 1'b1;
      else if (st == LT_ACTIVE && moved) armed <= 1'b0;
      if (trig) tries <= '0;
      else if (reset_exit && tries != 4'hF) tries <= tries + 4'd1;
    end

  // Up since the last RESET
  logic was_up;
  always_ff @(posedge clk)
    if (rst || st == LT_RESET) was_up <= 1'b0;
    else if (st == LT_ACTIVE) was_up <= 1'b1;

  // The Track level of the last park in ACTIVE
  logic park_seen, park_lvl;
  wire parked = st == LT_ACTIVE && !recalInProgress;
  always_ff @(posedge clk)
    if (rst) begin
      park_seen <= 1'b0;
      park_lvl <= 1'b0;
    end else if (parked) begin
      park_seen <= 1'b1;
      park_lvl <= mbCtrlIo_txTrackLevel;
    end

  // The tuner gives up on training, which it may do only in MBINIT and
  // MBTRAIN while they are not paused
  wire tuner_fail = phyTrainIo_fail && st inside {LT_MBINIT, LT_MBTRAIN} &&
                    !paused;
  wire local_err = trainingTimedout || mbinit_error || mbtrain_error ||
                   tuner_fail;
  // Training given up, on a timeout, an error or a TRAINERROR handshake,
  // set below with err_pend. MBTrainSM counts its own error a cycle late,
  // so what it is told leaves that error out of the cycle it is raised.
  logic gave_up, gave_up_mbt;

  // ==========================================================================
  // Assumptions
  // ==========================================================================
  // RDI status and the Adapter's request use only defined codes. Owed by
  // the RDI state machine and the Adapter.
  assume_lt_sts_legal: assume property (
    rdi_plStateSts inside {STS_RESET, STS_ACTIVE, STS_PMNAK, STS_L1, STS_L2,
                           STS_LINKRESET, STS_LINKERROR, STS_RETRAIN,
                           STS_DISABLED});
  assume_lt_req_legal: assume property (
    rdi_lpStateReq inside {REQ_NOP, REQ_ACTIVE, REQ_L1, REQ_L2,
                           REQ_LINKRESET, REQ_RETRAIN, REQ_DISABLED});
  // LinkError is left only for Reset. Owed by the RDI state machine.
  assume_lt_linkerror_exit: assume property (
    $past(rdi_plStateSts) == STS_LINKERROR && rdi_plStateSts != STS_LINKERROR
    |-> rdi_plStateSts == STS_RESET);

  // The residency timeout is scaled like the 8 ms and software may write it
  // at any time
  assume_lt_tmo_scaled: assume property (residencyTimeout <= T);

  // The Target Link Width is x16 or x8, as a Logical Lane Map code. Owed
  // by the register block, and within scope.
  assume_lt_target_width: assume property (
    initWidthCode inside {3'b011, 3'b001});

  // Within scope software sets at most 32 GT/s, and UcieRegBridge ties SFES
  // to 0 as Management Transport is unsupported. Owed by the register block.
  assume_lt_settings_scope: assume property (
    localPhyParamSettings_bits_maxDataRate <= 4'h5 &&
    !localPhyParamSettings_bits_sbFeatExt);

  // MBInitSM and MBTrainSM report defined sub-states and nothing while in
  // reset, through their props (`assume_mil_state_legal`,
  // `assume_mil_reset_idle`, `assume_mtl_state_legal`,
  // `assume_mtl_reset_idle`). The engines are quiet in reset through
  // D2CQuiet_props.

  // The tuner picks the 4 GT/s cap in RESET and holds it
  assume_lt_cap_held: assume property (
    st != LT_RESET && $past(st) != LT_RESET |-> $stable(phyTrainIo_cap4GT));

  // The reader's clients ask only for the kinds of window it takes, as
  // mbinit and d2c_engines prove, and the LTSM passes one client's request
  // whole
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c0 (
    .clk, .rst, .req_valid(pr_c0_valid), .req_type(pr_c0_type),
    .req_aggregate(pr_c0_aggregate), .req_consecutive(pr_c0_consecutive));
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c1 (
    .clk, .rst, .req_valid(pr_c1_valid), .req_type(pr_c1_type),
    .req_aggregate(pr_c1_aggregate), .req_consecutive(pr_c1_consecutive));
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c2 (
    .clk, .rst, .req_valid(pr_c2_valid), .req_type(pr_c2_type),
    .req_aggregate(pr_c2_aggregate), .req_consecutive(pr_c2_consecutive));
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c3 (
    .clk, .rst, .req_valid(pr_c3_valid), .req_type(pr_c3_type),
    .req_aggregate(pr_c3_aggregate), .req_consecutive(pr_c3_consecutive));
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c4 (
    .clk, .rst, .req_valid(pr_c4_valid), .req_type(pr_c4_type),
    .req_aggregate(pr_c4_aggregate), .req_consecutive(pr_c4_consecutive));
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b1)) u_pr_out (
    .clk, .rst, .req_valid(patternReaderIo_req_valid),
    .req_type(patternReaderIo_req_bits_patternType),
    .req_aggregate(patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(patternReaderIo_req_bits_doConsecutiveCount));

  // MBInitSM as mbinit proves it, and what the LTSM owes it
  MBInitToLtsm_props #(.MBINIT_IS_DUT(1'b0)) u_mbinit (
    .clk, .rst(rst || sub_reset), .start(mbinit_start), .done(mbinit_done),
    .error(mbinit_error), .step(mbinit_step), .stall(mbinit_stall),
    .paused(mbinit_paused), .width_valid(mbinit_width_valid),
    .state(mbinit_state), .interop_fail(mbinit_interop_fail),
    .reversal(mbinit_reversal), .negotiated(mbinit_negotiated),
    .neg_bits(mbinit_negotiated_bits), .adv_phase(mbinit_adv_phase),
    .by8(mbinit_neg_x8), .tx_code(mbinit_apply_tx),
    .rx_code(mbinit_apply_rx), .d2c_req_start(mbinit_d2c_req_start),
    .d2c_req_done(mbinit_d2c_req_done), .d2c_rsp_start(mbinit_d2c_rsp_start),
    .using_writer(mbinit_pw_using), .using_reader(mbinit_pr_using),
    .pw_fire(pw_c0_valid && pw_c0_req_ready), .loc_rate(mbinit_loc_rate),
    .neg_rate(mbinit_neg_rate),
    .sb_rx_valid(st == LT_MBINIT && sbLaneIo_rx_valid),
    .sb_rx_data(sbLaneIo_rx_bits_data), .req_rx_ready(mbinit_req_rx_ready),
    .rsp_rx_ready(mbinit_rsp_rx_ready));
  LtsmToMBInit_props #(.LTSM_IS_DUT(1'b1)) u_to_mbinit (
    .clk, .rst(rst || sub_reset), .start(mbinit_start),
    .loc_valid(mbinit_loc_valid), .loc_bits(mbinit_loc_bits),
    .width_code(mbinit_width_code), .loc_rate(mbinit_loc_rate),
    .loc_sfes(mbinit_loc_sfes), .pause_after_param(mbinit_pause),
    .pause_resume(mbinit_resume));

  // MBTrainSM as mbtrain proves it, and what the LTSM owes it
  MBTrainToLtsm_props #(.MBTRAIN_IS_DUT(1'b0)) u_mbtrain (
    .clk, .rst(rst || sub_reset), .in_mbtrain(st == LT_MBTRAIN),
    .start(mbtrain_start), .live(!gave_up_mbt), .done(mbtrain_done),
    .goto_valid(mbtrain_goto_valid), .goto(mbtrain_goto),
    .step(mbtrain_step), .stall(mbtrain_stall),
    .paused(mbtrain_paused), .freq_valid(mbtrain_freq_valid),
    .clear_retrain(mbtrain_clear_retrain), .tx_width(mbtrain_tx_width),
    .rx_width(mbtrain_rx_width), .error(mbtrain_error),
    .state(mbtrain_state), .phy_in_retrain,
    .fwclk(rxClkCalSendFwClkPattern), .trk(rxClkCalSendTrkPattern),
    .local_lanes(mbtrain_local), .remote_lanes(mbtrain_remote),
    .new_local(mbtrain_new_local), .new_remote(mbtrain_new_remote),
    .by8(mbtrain_by8), .req_start(mbtrain_req_start),
    .req_done(mbtrain_req_done), .rsp_start(mbtrain_rsp_start),
    .sb_rx_valid(mbtrain_req_rx), .sb_rx_data(sbLaneIo_rx_bits_data),
    .req_rx_ready(mbtrain_req_rx_ready), .rsp_rx_ready(mbtrain_rsp_rx_ready));
  LtsmToMBTrain_props #(.LTSM_IS_DUT(1'b1)) u_to_mbtrain (
    .clk, .rst(rst || sub_reset), .in_mbtrain(st == LT_MBTRAIN),
    .start(mbtrain_start), .live(!gave_up), .done(mbtrain_done),
    .state(mbtrain_state), .goto_valid(mbtrain_goto_valid),
    .goto(mbtrain_goto),
    .phy_in_retrain, .clear_retrain(mbtrain_clear_retrain),
    .pause(mbtrain_pause), .pause_resume(mbtrain_resume),
    .local_lanes(mbtrain_local), .remote_lanes(mbtrain_remote),
    .tx_width(mbtrain_tx_width), .new_local(mbtrain_new_local),
    .rx_width(mbtrain_rx_width), .new_remote(mbtrain_new_remote),
    .max_rate({1'b0, mbtrain_rate}), .by8(mbtrain_by8),
    .sw_valid(mbtrain_sw_valid), .sw_degrade(mbtrain_sw_degrade),
    .sb_rx_valid(mbtrain_req_rx || mbtrain_resp_rx),
    .sb_tx_ready(mbtrain_req_tx_ready || mbtrain_resp_tx_ready));

  // RDI goes Active in LINKINIT, and the registers clear a Start held into
  // ACTIVE the cycle after. Owed by the register block.
  assume_lt_start_clear: assume property (
    st == LT_ACTIVE && moved && swStartLinkTraining |=>
      !swStartLinkTraining);
  cover_lt_start_held_active: cover property (
    st == LT_ACTIVE && moved && swStartLinkTraining);

  // A requester engine is quiet unless started or in a test it began, as
  // d2c_engines proves. Its reset is the LTSM's RESET.
  for (genvar i = 0; i < 8; i += 2) begin : g_d2c_req
    D2CQuiet_props #(.ENGINE_IS_DUT(1'b0)) u_quiet (
      .clk, .rst(rst || sub_reset), .start(d2c_start[i]), .done(d2c_done[i]),
      .remote_test(1'b0), .tx_valid(d2c_tx_valid[i]),
      .rx_ready(d2c_rx_ready[i]), .using_pattern(d2c_using[i]));
  end
  // A responder is quiet unless started or in a test the remote began, as
  // d2c_engines proves. The LTSM starts it only in MBINIT and MBTRAIN, and the
  // remote ends its last test before the substate ends, so it runs only there,
  // and may finish a message in TRAINERROR.
  localparam logic [7:0] D2C_REQ = 8'h55, D2C_RSP = 8'hAA;
  assume_lt_d2c_rsp: assume property (
    !(st inside {LT_MBINIT, LT_MBTRAIN, LT_TRAINERROR}) |->
      (d2c_tx_valid & D2C_RSP) == '0 && (d2c_rx_ready & D2C_RSP) == '0);

  // The remote runs one test at a time, so the responders it drives never share
  // a pattern engine. A responder holds its engine only while started, done
  // included, since the remote ends a test, with the End resp and a message of
  // its own over the sideband, before it leaves the substate. Once the LTSM
  // gives training up it drops the start, and the remote's test may run on
  // until RESET clears the engine, as d2c_engines proves.
  assume_lt_rsp_one: assume property (
    !(d2c_using[1] && d2c_using[3]) && !(d2c_using[5] && d2c_using[7]));
  for (genvar i = 1; i < 8; i += 2) begin : g_d2c_rsp
    assume_lt_rsp_using: assume property (
      d2c_using[i] |-> !sub_reset && (d2c_start[i] ||
        $past(d2c_using[i] && !sub_reset) && gave_up));
  end
  // One client at a time on the pattern writer and on the reader, which
  // the crossings and engines assume
  logic [4:0] pw_users, pr_users;
  assign pw_users = {d2c_using[7], d2c_using[5], d2c_using[2], d2c_using[0],
                     mbinit_pw_using};
  assign pr_users = {d2c_using[6], d2c_using[4], d2c_using[3], d2c_using[1],
                     mbinit_pr_using};
  assert_lt_one_writer: assert property ($countones(pw_users) <= 1);
  assert_lt_one_reader: assert property ($countones(pr_users) <= 1);
  // Each engine takes only its test's messages and only in that test, as
  // d2c_engines proves. Engine i runs test i/2, with requesters at even i.
  logic [7:0] d2c_open;
  for (genvar i = 0; i < 8; i++) begin : g_d2c_claim
    D2CClaim_props #(.ENGINE_IS_DUT(1'b0), .TEST(i / 2),
                     .REQUESTER(i % 2 == 0)) u_claim (
      .clk, .rst(rst || sub_reset), .start(d2c_start[i]), .done(d2c_done[i]),
      .rx_valid(sbLaneIo_rx_valid), .rx_data(sbLaneIo_rx_bits_data),
      .rx_ready(d2c_rx_ready[i]));
    assign d2c_open[i] = u_claim.open;
  end
  // The remote runs one test of each kind at a time, so at most one Tx
  // responder and one Rx responder are in a test. That test ends before the
  // remote leaves the substate, so it lasts only while the responder is
  // started, or until RESET once training is given up.
  assume_lt_rsp_open_one: assume property (
    !(d2c_open[1] && d2c_open[3]) && !(d2c_open[5] && d2c_open[7]));
  for (genvar i = 1; i < 8; i += 2) begin : g_d2c_rsp_open
    assume_lt_rsp_open: assume property (
      d2c_open[i] |-> d2c_start[i] || $past(d2c_open[i]) && gave_up);
  end
  // Every packet has at most one taker among the LTSM's clients, which is the
  // Chisel assert "Multiple modules asserting RX ready"
  assert_lt_sb_one_claim: assert property ($countones(sb_claims) <= 1);
  // LogicalPhy gives the same packets to the RDI, which takes only its Link
  // Management messages. Past SBINIT the LTSM takes only a packet offered,
  // and never one of those, so the two never take the same packet.
  assert_lt_sb_not_rdi: assert property (
    sbLaneIo_rx_ready && !(st inside {LT_RESET, LT_SBINIT}) |->
      sbLaneIo_rx_valid &&
      !(sbLaneIo_rx_bits_data[21:14] inside {8'h01, 8'h02}));
  // Our Receiver's recal drains a late adjust resp after ACTIVE, while
  // MBTrainSM may be claiming its own BAh messages
  cover_lt_sb_claim_rq_late: cover property (
    sb_claims[15] && st == LT_MBTRAIN);
  cover_lt_sb_claim_d2c: cover property (
    st == LT_MBTRAIN && sbLaneIo_rx_valid && (d2c_rx_ready & D2C_RSP) != '0);
  // MBInitSM and MBTrainSM run on after the LTSM stops them, so the Trainer
  // sees their calibration starts, actions and results only in their own state
  // while it runs, not through a TRAINERROR request, and no calibration runs on
  // in TRAINERROR
  assert_lt_trainer_cut: assert property (
    (st != LT_MBINIT |-> !phyTrainIo_mbInitCalStart) and
    (!(st == LT_MBTRAIN && mbtrain_start && !gave_up) |->
       !phyTrainIo_txSelfCalStart && !phyTrainIo_rxClkCalStart &&
       !phyTrainIo_action_ready && !phyTrainIo_result_valid &&
       !phyTrainIo_remoteResult_valid));
  cover_lt_trainer_cut: cover property (
    st == LT_TRAINERROR && $past(st == LT_MBTRAIN) && mbtrain_state == 4'd3);
  cover_lt_trainer_cut_wait: cover property (
    st == LT_MBTRAIN && trainingTimedout && te_send_req &&
    mbtrain_state == 4'd3);

  // MBTrainSM's and MBInitSM's shares of it, as mbtrain and mbinit prove
  // them on their own ports, in the code the LTSM shows for their states
  logic [4:0] trn_mbt_state, trn_mbi_state;
  assign trn_mbt_state = st != LT_MBTRAIN ? 5'h18 :
    mbtrain_state <= 4'd12 ? 5'(mbtrain_state) + 5'h08 : 5'h13;
  assign trn_mbi_state = mbinit_state <= 3'd5 ? 5'(mbinit_state) + 5'h02 :
                                                5'h07;
  TrainerIntf_props #(.LTSM_IS_DUT(1'b0), .PART(1)) u_trainer_mbt (
    .clk, .rst(rst || sub_reset),
    .in_part(st == LT_MBTRAIN && !u_mbtrain.off),
    .state(trn_mbt_state), .action_valid(mbtrain_act_valid),
    .action_ready(mbtrain_act_ready), .action_kind(mbtrain_act_kind),
    .action_test(mbtrain_act_test),
    .result_valid(mbtrain_res_valid), .result_ready(mbtrain_res_ready),
    .init_cal_done(1'b0), .tx_dec_fire(1'b0), .tx_dec_finish(1'b0),
    .eng_start(|mbtrain_req_start), .eng_done(|mbtrain_req_done),
    .eng_sweep(mbtrain_req_start[1] || mbtrain_req_start[3]),
    .eng_res(|mbtrain_req_res));
  TrainerIntf_props #(.LTSM_IS_DUT(1'b0), .PART(2)) u_trainer_mbi (
    .clk, .rst(rst || sub_reset), .in_part(1'b1), .state(trn_mbi_state),
    .action_valid(1'b0), .action_ready(1'b0), .action_kind(1'b0),
    .action_test(1'b0),
    .result_valid(1'b0), .result_ready(1'b0),
    .init_cal_done(phyTrainIo_mbInitCalDone), .tx_dec_fire(1'b0),
    .tx_dec_finish(1'b0), .eng_start(1'b0), .eng_done(1'b0),
    .eng_sweep(1'b0), .eng_res(1'b0));

  // What the Trainer assumes of the LTSM over PhyTrainIO
  TrainerIntf_props #(.LTSM_IS_DUT(1'b1)) u_trainer (
    .clk, .rst, .in_part(1'b1), .state(phyTrainIo_ltsmState),
    .action_valid(phyTrainIo_action_valid),
    .action_ready(phyTrainIo_action_ready),
    .action_kind(phyTrainIo_action_bits_kind),
    .action_test(phyTrainIo_action_bits_testKind),
    .result_valid(phyTrainIo_result_valid),
    .result_ready(phyTrainIo_result_ready),
    .init_cal_done(phyTrainIo_mbInitCalDone),
    .tx_dec_fire(phyTrainIo_eyeDecision_valid &&
                 phyTrainIo_eyeDecision_ready &&
                 phyTrainIo_eyeDecision_bits_target == 1'b0),
    .tx_dec_finish(phyTrainIo_eyeDecision_bits_kind),
    .eng_start(1'b0), .eng_done(1'b0), .eng_sweep(1'b0), .eng_res(1'b0));
  // The requester engines give their results once a test, the Tx eye
  // sweep once a step, as d2c_engines proves
  for (genvar i = 0; i < 4; i++) begin : g_step
    D2CStep_props #(.ENGINE_IS_DUT(1'b0), .HAS_DECISION(i == 1)) u_step (
      .clk, .rst(rst || sub_reset), .start(d2c_start[2 * i]),
      .done(d2c_done[2 * i]), .res_valid(d2c_req_res[i]),
      .dec_fire(i == 1 && txew_dec_valid && txew_dec_ready),
      .dec_finish(txew_dec_bits));
  end

  cover_lt_writer_handoff: cover property (
    d2c_using[0] ##[1:$] !d2c_using[0] ##[1:$] d2c_using[2]);

  // Each reader client holds the reader from its request to its response,
  // as mbinit and d2c_engines prove
  logic [4:0] pr_c_valid, pr_c_req_ready, pr_c_resp_valid, pr_c_resp_ready;
  assign pr_c_valid = {pr_c4_valid, pr_c3_valid, pr_c2_valid, pr_c1_valid,
                       pr_c0_valid};
  assign pr_c_req_ready = {pr_c4_req_ready, pr_c3_req_ready,
                           pr_c2_req_ready, pr_c1_req_ready, pr_c0_req_ready};
  assign pr_c_resp_valid = {pr_c4_resp_valid, pr_c3_resp_valid,
                            pr_c2_resp_valid, pr_c1_resp_valid,
                            pr_c0_resp_valid};
  assign pr_c_resp_ready = {pr_c4_resp_ready, pr_c3_resp_ready,
                            pr_c2_resp_ready, pr_c1_resp_ready,
                            pr_c0_resp_ready};
  for (genvar i = 0; i < 5; i++) begin : g_pr_client
    PatternReaderClient_props #(.CLIENT_IS_DUT(1'b0)) u_prc (
      .clk, .rst(rst || sub_reset), .using_reader(pr_users[i]),
      .req_valid(pr_c_valid[i]), .req_ready(pr_c_req_ready[i]),
      .resp_valid(pr_c_resp_valid[i]), .resp_ready(pr_c_resp_ready[i]));
  end
  // A reader window runs from the request taken to the response taken, as
  // pattern_reader_cross counts it, and RESET ends it. The reader decodes the
  // remote's lane code with the x8 setting, so both hold through it, as
  // pattern_reader_cross and pattern_reader assume.
  logic pr_armed;
  always_ff @(posedge clk or posedge rst)
    if (rst) pr_armed <= 1'b0;
    else if (patternReaderIo_req_valid && patternReaderIo_req_ready)
      pr_armed <= 1'b1;
    else if (patternReaderIo_resp_valid && patternReaderIo_resp_ready ||
             sub_reset)
      pr_armed <= 1'b0;
  // The writer crossing's host, as pattern_writer_cross proves it. It is
  // not reset with the LTSM, so a run may outlast RESET.
  PatternWriterHost_props #(.HOST_IS_DUT(1'b0)) u_pw_host (
    .clk, .rst, .req_valid(patternWriterIo_req_valid),
    .req_ready(patternWriterIo_req_ready),
    .complete(patternWriterIo_resp_complete));
  // Each writer client holds the writer from its request to its complete,
  // which the LTSM passes to every client, as mbinit and d2c_engines prove
  logic [4:0] pw_c_valid, pw_c_req_ready;
  assign pw_c_valid = {pw_c4_valid, pw_c3_valid, pw_c2_valid, pw_c1_valid,
                       pw_c0_valid};
  assign pw_c_req_ready = {pw_c4_req_ready, pw_c3_req_ready,
                           pw_c2_req_ready, pw_c1_req_ready, pw_c0_req_ready};
  for (genvar i = 0; i < 5; i++) begin : g_pw_client
    PatternWriterClient_props #(.CLIENT_IS_DUT(1'b0)) u_pwc (
      .clk, .rst(rst || sub_reset), .using_writer(pw_users[i]),
      .req_valid(pw_c_valid[i]), .req_ready(pw_c_req_ready[i]),
      .complete(patternWriterIo_resp_complete));
  end
  // A writer run goes from the request taken to its complete. LogicalPhy
  // runs the writer at quarter rate from the negotiated clock phase at 24
  // or 32 GT/s, which pattern_writer takes as held for a run. RESET drops
  // the rate under a run still in flight, as the writer is not abandoned
  // with the LTSM, but the transmitters are off then.
  logic pw_armed, quarter;
  always_ff @(posedge clk or posedge rst)
    if (rst) pw_armed <= 1'b0;
    else if (patternWriterIo_req_valid && patternWriterIo_req_ready)
      pw_armed <= 1'b1;
    else if (patternWriterIo_resp_complete) pw_armed <= 1'b0;
  assign quarter = negotiatedPhyParamSettings_valid &&
                   negotiatedPhyParamSettings_bits_clockPhase &&
                   phyCtrlIo_freqSel inside {4'd4, 4'd5};
  assert_lt_pw_rate_held: assert property (
    pw_armed && !$past(st == LT_RESET) |-> $stable(quarter));
  cover_lt_pw_quarter: cover property (pw_armed && quarter);
  assert_lt_pr_lanes_held: assert property (
    pr_armed |-> $stable(remoteTxFunctionalLanes) && $stable(negotiatedBy8));
  cover_lt_pr_window: cover property (
    pr_armed && st == LT_MBTRAIN ##1
      patternReaderIo_resp_valid && patternReaderIo_resp_ready);
  // Every reader window ends in training, so none is open or asked for once
  // the link leaves MBTRAIN for LINKINIT, which the RX domain needs as the
  // reader shares its LFSR with the descrambler
  assert_lt_no_reader_window: assert property (
    st inside {LT_LINKINIT, LT_ACTIVE} |->
      !pr_armed && !patternReaderIo_req_valid);
  cover_lt_no_reader_window: cover property (
    st == LT_LINKINIT && $past(st == LT_MBTRAIN));

  // The engines are started only for MBINIT and MBTRAIN
  assert_lt_d2c_start_where: assert property (
    d2c_start != '0 |-> st inside {LT_MBINIT, LT_MBTRAIN});
  // The requesters are quiet outside MBINIT, MBTRAIN and TRAINERROR, as
  // MBInitSM and MBTrainSM leave no test of theirs open when they hand over
  assert_lt_d2c_req_quiet: assert property (
    !(st inside {LT_MBINIT, LT_MBTRAIN, LT_TRAINERROR}) |->
      (d2c_tx_valid & D2C_REQ) == '0 && (d2c_rx_ready & D2C_REQ) == '0);
  cover_lt_d2c_req_mbtrain: cover property (
    st == LT_MBTRAIN && (d2c_tx_valid & D2C_REQ) != '0);

  // ==========================================================================
  // State arcs
  // ==========================================================================
  // Out of reset the LTSM is in RESET
  assert_lt_init: assert property (first |-> st == LT_RESET);
  // Every move is an arc of the link training state machine
  assert_lt_arc: assert property (moved |-> arc_ok(st_q, st));
  // L1/L2 is never entered, as RDI never reaches PM
  assert_lt_no_pm: assert property (st != LT_L1_L2);
  // The sub-state machines are held in reset exactly in RESET
  assert_lt_sub_reset: assert property (sub_reset == (st == LT_RESET));

  // ==========================================================================
  // Timeouts
  // ==========================================================================
  // A state that runs out of time asks for TRAINERROR, or escalates
  assert_lt_timeout: assert property (
    timed(st) && !te_send_req && tmo_hit |->
      ##[0:2] (te_send_req || st == LT_TRAINERROR || forceRdiLinkError));
  // A tuner that gives up takes training to TRAINERROR through its
  // handshake, or escalates
  assert_lt_tuner_fail: assert property (
    tuner_fail && !te_send_req |->
      ##[0:2] (te_send_req || st == LT_TRAINERROR || forceRdiLinkError));
  cover_lt_tuner_fail: cover property (
    tuner_fail && st == LT_MBTRAIN ##[1:$] st == LT_TRAINERROR);
  // A state is never timed out early
  assert_lt_timeout_not_early: assert property (
    $rose(trainingTimedout) |-> $past(tmo_hit || te_time >= T));
  cover_lt_timeout_short: cover property (
    $rose(trainingTimedout) && tmo != '0 && tmo < T && !te_send_req);
  cover_lt_timeout_none: cover property (
    timed(st) && residencyTimeout == '0 && state_time == T ##1
      timed(st) && !trainingTimedout);
  // Software sees the time left against the timeout it set, and all ones
  // with none
  assert_lt_residency_left: assert property (
    timed(st) && !te_send_req && !moved |->
      phyTrainIo_residencyLeft == (residencyTimeout == '0 ? '1 :
        tmo_hit ? '0 : residencyTimeout - state_time));
  // The flag stays until TRAINERROR
  assert_lt_timeout_kept: assert property (
    $fell(trainingTimedout) |-> $past(st) == LT_TRAINERROR);

  // ==========================================================================
  // RESET and the triggers
  // ==========================================================================
  // 4 ms in RESET on every entry
  assert_lt_reset_residency: assert property (
    reset_exit |-> $past(reset_time) + 8'd1 >= RESET_RESIDENCY);
  // Power and clocks are up
  assert_lt_reset_exit: assert property (
    reset_exit |-> $past(pwrGood && phyCtrlIo_pllLock));
  // Training needs a trigger since the Link was last up
  assert_lt_reset_trigger: assert property (
    reset_exit |-> $past(armed || trig));
  // Training is tried at most 1 + 3 times for one trigger
  assert_lt_retry_bound: assert property (tries <= 4'd4);
  // The mainband is at 4 GT/s from RESET through MBINIT
  assert_lt_rate_slow: assert property (
    (st inside {LT_SBINIT, LT_MBINIT} ||
     (st == LT_RESET && st_q == LT_RESET)) |-> phyCtrlIo_freqSel == '0);
  // The rate changes only in a MBTRAIN that goes on, never once a timeout, an
  // error or a TRAINERROR handshake has begun, and back to 4 GT/s in RESET
  assert_lt_rate_where: assert property (
    $changed(phyCtrlIo_freqSel) |-> $past(st == LT_RESET) ||
      st == LT_MBTRAIN && $past(st == LT_MBTRAIN && mbtrain_start &&
        !gave_up));
  cover_lt_rate_where: cover property (
    $changed(phyCtrlIo_freqSel) && $past(st == LT_MBTRAIN));
  // Mainband transmitters tri-stated in RESET, SBINIT and TRAINERROR
  assert_lt_tristate: assert property (
    st inside {LT_RESET, LT_SBINIT, LT_TRAINERROR} |->
      tx_data_en == '0 && !mbCtrlIo_txClkEn && !mbCtrlIo_txValidEn &&
      !mbCtrlIo_txTrackEn);
  // Sideband transmitter held low in RESET
  assert_lt_reset_sb_quiet: assert property (
    st == LT_RESET |-> !sbLaneIo_tx_valid);
  // Sideband receiver always on
  assert_lt_sb_rx_on: assert property (sbCtrlIo_rxEn);

  // ==========================================================================
  // SBINIT
  // ==========================================================================
  // SBInitSM runs only in SBINIT, until done or the timeout
  assert_lt_sbinit_start: assert property (
    (sbinit_start |-> st == LT_SBINIT) and
    (st == LT_SBINIT && !sbinit_done && !trainingTimedout |-> sbinit_start));
  // MBINIT follows SBINIT's done
  assert_lt_sbinit_exit: assert property (
    st == LT_MBINIT && st_q == LT_SBINIT |-> $past(sbinit_done));
  // A SBINIT timeout goes to TRAINERROR with no handshake
  assert_lt_sbinit_timeout: assert property (
    st == LT_SBINIT && tmo_hit && !sbinit_done |->
      ##[1:2] st == LT_TRAINERROR);

  // ==========================================================================
  // MBINIT and MBTRAIN
  // ==========================================================================
  // The Max IO Link Speed software set when training started, which
  // MBINIT.PARAM advertises
  logic [3:0] loc_rate_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) loc_rate_q <= '0;
    else if (st == LT_RESET && localPhyParamSettings_valid)
      loc_rate_q <= localPhyParamSettings_bits_maxDataRate;

  // PHYRETRAIN sends our encoding once, and the remote compares its own with
  // it. Software may write Runtime Link Test Control at any time, so the
  // encoding holds from PHYRETRAIN entry, and the remote's req is resolved
  // against the one we sent, as the remote resolves it.
  localparam logic [2:0] ENC_TXSELFCAL = 3'b001, ENC_SPEEDIDLE = 3'b010,
                         ENC_REPAIR = 3'b100;
  function automatic logic [2:0] resolve(logic [2:0] a, logic [2:0] b);
    if (a == ENC_SPEEDIDLE || b == ENC_SPEEDIDLE) return ENC_SPEEDIDLE;
    if (a == ENC_REPAIR || b == ENC_REPAIR) return ENC_REPAIR;
    return ENC_TXSELFCAL;
  endfunction
  assert_lt_retrain_enc_held: assert property (
    st == LT_PHYRETRAIN && $past(st == LT_PHYRETRAIN) |->
      $stable(retrain_local_enc));
  assert_lt_retrain_resolved: assert property (
    $past(retrain_remote_valid && st == LT_PHYRETRAIN) |->
      retrain_resolved ==
        resolve($past(retrain_local_enc), $past(retrain_remote_enc)));
  cover_lt_retrain_resolved: cover property (
    $past(retrain_remote_valid && st == LT_PHYRETRAIN) &&
    retrain_resolved != ENC_TXSELFCAL);

  // RESET loads the Target Link Width into the lane maps, and MBINIT starts
  // only after that, out of RESET. The sub-state reset holds MBInitSM in RESET,
  // so mbinit takes this as its own width load.
  logic width_loaded;
  always_ff @(posedge clk or posedge rst)
    if (rst) width_loaded <= 1'b0;
    else if (widthReset) width_loaded <= 1'b1;
  assert_lt_width_loaded: assert property (
    mbinit_start |-> width_loaded && !widthReset);

  // The hardware tuner trains only at 4 GT/s, encoding 0h, so MBINIT.PARAM
  // advertises no more. Software's side advertises what software set.
  assert_lt_rate_cap: assert property (
    st == LT_MBINIT |->
      mbinit_loc_rate == (phyTrainIo_cap4GT ? 4'h0 : loc_rate_q));
  // The remote calibrates its clock path on our forwarded clock, so no
  // Transmitter circuit or PI phase parameter moves in RXCLKCAL
  assert_lt_rxclkcal_hold: assert property (
    st == LT_MBTRAIN && mbtrain_state == MT_RXCLKCAL |-> phyTrainIo_txHold);
  cover_lt_rate_cap: cover property (
    st == LT_MBINIT && phyTrainIo_cap4GT && loc_rate_q != '0);
  // The rest of what MBINIT.PARAM advertises is what software set when training
  // started, the UCIe-S x8 and TARR bits among them. The registers build those
  // from SPMW, Force x8 Width and TARR enable.
  logic loc_valid_q;
  logic [11:0] loc_set_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      loc_valid_q <= 1'b0;
      loc_set_q <= '0;
    end else if (st == LT_RESET) begin
      loc_valid_q <= localPhyParamSettings_valid;
      if (localPhyParamSettings_valid)
        loc_set_q <= {localPhyParamSettings_bits_voltageSwing,
                      localPhyParamSettings_bits_clockMode,
                      localPhyParamSettings_bits_clockPhase,
                      localPhyParamSettings_bits_ucieSx8,
                      localPhyParamSettings_bits_sbFeatExt,
                      localPhyParamSettings_bits_txAdjRuntime,
                      localPhyParamSettings_bits_moduleId};
    end
  assert_lt_settings_advertised: assert property (
    st == LT_MBINIT |-> mbinit_loc_valid == loc_valid_q &&
      {mbinit_loc_bits[15:11], mbinit_loc_bits[6:0]} == loc_set_q);
  cover_lt_settings_x8_tarr: cover property (
    st == LT_MBINIT && mbinit_loc_bits[4] && mbinit_loc_bits[2]);
  // MBInitSM and MBTrainSM run only in their states, until done or the
  // timeout
  assert_lt_sub_start: assert property (
    (mbinit_start |-> st == LT_MBINIT) and
    (st == LT_MBINIT && !mbinit_done && !trainingTimedout |-> mbinit_start)
    and (mbtrain_start |-> st == LT_MBTRAIN) and
    (st == LT_MBTRAIN && !mbtrain_done && !trainingTimedout |->
       mbtrain_start));
  // MBTRAIN follows MBINIT's done
  assert_lt_mbinit_exit: assert property (
    st == LT_MBTRAIN && st_q == LT_MBINIT |-> $past(mbinit_done));

  // ==========================================================================
  // LINKINIT and ACTIVE
  // ==========================================================================
  // LINKINIT only from MBTRAIN's hand over
  assert_lt_linkinit_entry: assert property (
    st == LT_LINKINIT && moved |->
      st_q == LT_MBTRAIN && $past(mbtrain_state) == MT_TOLINKINIT);
  // The scrambler is reset exactly on entering LINKINIT
  assert_lt_scrambler_reset: assert property (
    (scramblerReset |=> st == LT_LINKINIT && moved) and
    (st == LT_LINKINIT && moved |-> $past(scramblerReset)));
  // A local error or timeout leads to TRAINERROR, so once one is seen the
  // LTSM takes no hand over to the next state. The error may be a pulse,
  // so it is held until TRAINERROR.
  logic err_pend;
  always_ff @(posedge clk or posedge rst)
    if (rst) err_pend <= 1'b0;
    else if (st inside {LT_TRAINERROR, LT_RESET}) err_pend <= 1'b0;
    else if (local_err) err_pend <= 1'b1;
  assert_lt_error_no_handover: assert property (
    st inside {LT_MBINIT, LT_MBTRAIN, LT_PHYRETRAIN, LT_LINKINIT} &&
      (local_err || err_pend) |=>
      st == $past(st) || st == LT_TRAINERROR);
  cover_lt_error_held: cover property (
    st == LT_MBTRAIN && err_pend && !local_err ##1 st == LT_TRAINERROR);
  // MBInitSM and MBTrainSM run on unheard once the LTSM gives them up, so
  // no test of theirs begins after a timeout or an error, or while a
  // TRAINERROR handshake is under way. Their rate is cut off the same way.
  assign gave_up = local_err || err_pend || te_send_req || te_remote ||
                   st == LT_TRAINERROR;
  assign gave_up_mbt = trainingTimedout || mbinit_error || tuner_fail ||
                       err_pend || te_send_req || te_remote ||
                       st == LT_TRAINERROR;
  assert_lt_d2c_start_live: assert property (
    d2c_start != '0 |-> (mbinit_start || mbtrain_start) && !gave_up);
  cover_lt_d2c_start_live: cover property (
    st == LT_MBTRAIN && d2c_start[0]);
  // Nor is a width they write taken then, as the reader may still be
  // decoding a remote test's lanes with the old one. REPAIR's restore to
  // full width is the LTSM's own, on its goto.
  assert_lt_width_live: assert property (
    (widthWrite_txValid || widthWrite_rxValid) && !mbtrain_goto_valid |->
      !gave_up);
  cover_lt_width_live: cover property (
    st == LT_MBTRAIN && widthWrite_rxValid && !mbtrain_goto_valid);
  // Both widths in LINKINIT and ACTIVE are codes the TX and RX controllers'
  // lane maps take once LogicalPhy narrows x8's 011b to 001b
  function automatic logic up_code(logic [2:0] code);
    return negotiatedBy8 ? code inside {3'b001, 3'b011, 3'b100, 3'b101}
                         : code inside {3'b001, 3'b010, 3'b011};
  endfunction
  assert_lt_lane_code_up: assert property (
    st inside {LT_LINKINIT, LT_ACTIVE} |->
      up_code(localTxFunctionalLanes) && up_code(remoteTxFunctionalLanes));
  // Both Lane maps give one width in LINKINIT and ACTIVE, as MBINIT and
  // MBTRAIN hand them over, which LogicalPhy checks in Active
  function automatic logic [4:0] width_of(logic [2:0] code);
    case (code)
      3'b011: return negotiatedBy8 ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction
  assert_lt_width_match: assert property (
    st inside {LT_LINKINIT, LT_ACTIVE} |->
      width_of(localTxFunctionalLanes) == width_of(remoteTxFunctionalLanes));
  cover_lt_width_x8_active: cover property (
    st == LT_ACTIVE && localTxFunctionalLanes != remoteTxFunctionalLanes);
  // Logical lanes of each Logical Lane Map code. On UCIe-S x8, 011b is the
  // module's eight lanes.
  function automatic logic [15:0] code_lanes(logic [2:0] c, logic by8);
    case (c)
      3'b001: return 16'h00FF;
      3'b010: return 16'hFF00;
      3'b011: return by8 ? 16'h00FF : 16'hFFFF;
      3'b100: return 16'h000F;
      3'b101: return 16'h00F0;
      default: return 16'h0000;
    endcase
  endfunction
  // A reversed Transmitter sends logical lane N-1-p on physical lane p
  function automatic logic [15:0] tx_phys(logic [15:0] l, logic rev,
                                          logic by8);
    logic [15:0] p;
    for (int i = 0; i < 16; i++)
      p[i] = !rev ? l[i] : by8 ? (i < 8 ? l[7-i] : 1'b0) : l[15-i];
    return p;
  endfunction
  wire [15:0] tx_width_lanes = tx_phys(
    code_lanes(localTxFunctionalLanes, negotiatedBy8), doLaneReversal,
    negotiatedBy8);
  // A Transmitter outside the width is tri-stated, except in REVERSALMB, which
  // uses every lane
  assert_lt_tx_lanes_off: assert property (
    !(st == LT_MBINIT && mbinit_state == MI_REVERSALMB) |->
      (tx_data_en & ~tx_width_lanes) == '0);
  // and each one inside is driven in LINKINIT and ACTIVE
  assert_lt_tx_lanes_up: assert property (
    st inside {LT_LINKINIT, LT_ACTIVE} |-> tx_data_en == tx_width_lanes);
  cover_lt_tx_degraded_up: cover property (
    st == LT_ACTIVE && localTxFunctionalLanes != 3'b011);
  cover_lt_tx_reversed_up: cover property (
    st == LT_ACTIVE && doLaneReversal && localTxFunctionalLanes != 3'b011);

  // MBINIT trains to the Target Link Width set as training started, taken in
  // RESET and held after
  logic [2:0] target_q;
  always_ff @(posedge clk)
    if (rst) target_q <= 3'b011;
    else if (st == LT_RESET) target_q <= initWidthCode;
  assert_lt_target_at_start: assert property (mbinit_width_code == target_q);
  // A write after the start waits for the next training
  cover_lt_target_held: cover property (
    st == LT_MBINIT && mbinit_width_code == 3'b001 &&
    initWidthCode == 3'b011);

  // Nothing of training is left on in ACTIVE, as the TX domain assumes
  assert_lt_active_quiet: assert property (
    st == LT_ACTIVE |-> !mbCtrlIo_txClkHeldLow &&
      !rxClkCalSendFwClkPattern && !rxClkCalSendTrkPattern);
  // Its pulses are spaced as the crossing into txDivClk needs
  LtsmToScramblerReset_props #(.LTSM_IS_DUT(1'b1)) u_to_scr_reset (
    .clk, .rst, .pulse(scramblerReset));
  // Data, Valid and Track are driven low in LINKINIT
  assert_lt_linkinit_lanes: assert property (
    st == LT_LINKINIT |->
      mbCtrlIo_txClkEn && mbCtrlIo_txValidEn && mbCtrlIo_txTrackEn &&
      !mbCtrlIo_txTrackPattern);
  // RDI is brought up in LINKINIT only
  assert_lt_bringup: assert property (rdi_doRdiBringup == (st == LT_LINKINIT));
  // ACTIVE only from LINKINIT once RDI is Active
  assert_lt_active_entry: assert property (
    st == LT_ACTIVE && moved |->
      st_q == LT_LINKINIT && $past(rdi_plStateSts) == STS_ACTIVE);
  // What the mainband trained with holds through LINKINIT and ACTIVE
  assert_lt_hold_up: assert property (
    st inside {LT_LINKINIT, LT_ACTIVE} &&
    st_q inside {LT_LINKINIT, LT_ACTIVE} |->
      $stable(phyCtrlIo_freqSel) && $stable(doLaneReversal) &&
      $stable(negotiatedBy8) && $stable(negotiatedPhyParamSettings_valid) &&
      $stable(negotiatedPhyParamSettings_bits_clockMode) &&
      $stable(negotiatedPhyParamSettings_bits_clockPhase));
  // No width write and no stuck-at Lane in LINKINIT or ACTIVE
  assert_lt_width_up: assert property (
    st inside {LT_LINKINIT, LT_ACTIVE} |->
      !widthWrite_txValid && !widthWrite_rxValid && !widthReset &&
      stuckAtLaneMask == '0);

  // ==========================================================================
  // Track between recalibrations
  // ==========================================================================
  // The recal responder runs in ACTIVE only
  assert_lt_recal_active: assert property (
    recal_in_active == (st == LT_ACTIVE));
  // and so does our Receiver's, which asks for the remote's Transmitter to
  // be adjusted only if the remote said it can
  assert_lt_rq_active: assert property (
    rq_in_active == (st == LT_ACTIVE) &&
    rq_tarr == negotiatedPhyParamSettings_bits_txAdjRuntime);
  // Track sends the pattern while asked
  assert_lt_track_on: assert property (
    st == LT_ACTIVE && recalInProgress |->
      mbCtrlIo_txTrackEn && mbCtrlIo_txTrackPattern);
  // Otherwise Track parks, and is Hi-Z on a terminated Link
  assert_lt_track_park: assert property (
    parked |->
      mbCtrlIo_txTrackEn == !remoteRxTerminated && !mbCtrlIo_txTrackPattern);
  // A park stays at one level the whole time
  assert_lt_track_hold: assert property (
    parked && st_q == LT_ACTIVE && !$past(recalInProgress) |->
      $stable(mbCtrlIo_txTrackLevel));
  // The next park, after a pattern, is at the other level
  assert_lt_track_alternate: assert property (
    parked && st_q == LT_ACTIVE && $past(recalInProgress) && park_seen |->
      mbCtrlIo_txTrackLevel != park_lvl);

  // ==========================================================================
  // PHYRETRAIN
  // ==========================================================================
  // Entered from ACTIVE once RDI is in Retrain, or from MBTRAIN's hand over
  assert_lt_retrain_entry: assert property (
    st == LT_PHYRETRAIN && moved |->
      (st_q == LT_ACTIVE && $past(rdi_plStateSts) == STS_RETRAIN) ||
      (st_q == LT_MBTRAIN && $past(mbtrain_state) == MT_TOPHYRETRAIN));
  // Data, Valid and Track driven low, the clock pair held low
  assert_lt_retrain_lanes: assert property (
    st == LT_PHYRETRAIN |->
      mbCtrlIo_txClkEn && mbCtrlIo_txClkHeldLow && mbCtrlIo_txValidEn &&
      mbCtrlIo_txTrackEn && !mbCtrlIo_txTrackPattern);
  // PHY_IN_RETRAIN is set by PHYRETRAIN
  assert_lt_in_retrain: assert property (
    (st_q == LT_PHYRETRAIN |-> phy_in_retrain) and
    ($rose(phy_in_retrain) |-> st_q == LT_PHYRETRAIN));
  // PHY_IN_RETRAIN is cleared only by RESET or MBTRAIN
  assert_lt_in_retrain_clear: assert property (
    $fell(phy_in_retrain) |-> $past(st == LT_RESET || mbtrain_clear_retrain));
  // The retrain handshake runs in PHYRETRAIN only
  assert_lt_prt_start: assert property (prt_start == (st == LT_PHYRETRAIN));
  // The retrain handshake only hears the sideband in PHYRETRAIN
  assert_lt_prt_routed: assert property (
    prt_req_rx_valid || prt_rsp_rx_valid |-> st == LT_PHYRETRAIN);
  // The retrain handshake hears a req, and a resp
  cover_lt_prt_routed_req: cover property (prt_req_rx_valid);
  cover_lt_prt_routed_rsp: cover property (prt_rsp_rx_valid);
  // The exit goes to the MBTRAIN sub-state the resolution names
  assert_lt_retrain_exit: assert property (
    st == LT_MBTRAIN && st_q == LT_PHYRETRAIN |->
      $past(prt_done && mbtrain_goto_valid &&
            mbtrain_goto == goto_of(prt_resolved)));
  // MBTrainSM is told the sub-state only at that exit
  assert_lt_goto_only: assert property (
    mbtrain_goto_valid |-> st == LT_PHYRETRAIN && prt_done);

  // ==========================================================================
  // TRAINERROR
  // ==========================================================================
  // Every state but SBINIT enters by the handshake or its timeout
  assert_lt_te_entry: assert property (
    st == LT_TRAINERROR && moved && st_q != LT_SBINIT |->
      $past(te_remote || (te_send_req && (te_req_done || te_time >= T))));
  // A response takes the LTSM there
  assert_lt_te_done: assert property (
    te_send_req && te_req_done && st != LT_TRAINERROR |=> st == LT_TRAINERROR);
  // 8 ms with no response also takes the LTSM to TRAINERROR
  assert_lt_te_timeout: assert property (
    te_send_req && te_time >= T && st != LT_TRAINERROR |=>
      st == LT_TRAINERROR);
  // The remote's request also takes the LTSM to TRAINERROR
  assert_lt_te_remote: assert property (
    te_remote && !(st inside {LT_RESET, LT_TRAINERROR}) |=>
      st == LT_TRAINERROR);
  // The request goes out from neither RESET nor SBINIT, and stops in
  // TRAINERROR
  assert_lt_te_req_where: assert property (
    te_send_req |->
      !(st inside {LT_RESET, LT_SBINIT}) &&
      !(st == LT_TRAINERROR && st_q == LT_TRAINERROR));
  // The remote's request is heard outside RESET and TRAINERROR
  assert_lt_te_wake: assert property (
    te_wake == !(st inside {LT_RESET, LT_TRAINERROR}));
  // The remote's request is answered from TRAINERROR
  assert_lt_te_resp: assert property (
    (te_send_resp |-> st == LT_TRAINERROR) and
    (st == LT_TRAINERROR && te_remote && !te_resp_done |-> te_send_resp));
  // RESET follows once packets are out and RDI has left LinkError
  assert_lt_te_exit: assert property (
    st == LT_RESET && st_q == LT_TRAINERROR |->
      $past(sbCtrlIo_allPacketsSent && rdi_plStateSts != STS_LINKERROR));

  // ==========================================================================
  // Error escalation
  // ==========================================================================
  // An error on an up Link is fatal and takes RDI to LinkError
  assert_lt_fatal_up: assert property (
    local_err && up(rdi_plStateSts) |=>
      fatalTrainingError && forceRdiLinkError);
  // A Start on an up Link takes it down for full training
  assert_lt_start_up: assert property (
    sw_rise && up(rdi_plStateSts) &&
    !(st inside {LT_RESET, LT_SBINIT, LT_TRAINERROR}) |=> forceRdiLinkError);
  // RDI going down takes a Link that was up to TRAINERROR
  assert_lt_link_down: assert property (
    was_up && down(rdi_plStateSts) &&
    !(st inside {LT_RESET, LT_SBINIT, LT_TRAINERROR}) |->
      ##[0:2] (te_send_req || st == LT_TRAINERROR));
  // RDI in LinkError stops training at once, even before the Link was ever
  // up, and assert_lt_te_exit keeps the LTSM in TRAINERROR until RDI leaves it
  assert_lt_linkerror_stops: assert property (
    rdi_plStateSts == STS_LINKERROR && timed(st) |->
      ##[0:2] (te_send_req || st == LT_TRAINERROR));
  // The escalation, pl_trainerror's source, holds until RDI leaves LinkError
  // for Reset
  logic fe_q, fe_le;
  always_ff @(posedge clk)
    if (rst) begin
      fe_q <= 1'b0;
      fe_le <= 1'b0;
    end else begin
      fe_q <= fatalTrainingError;
      fe_le <= fatalTrainingError &&
               (fe_le || rdi_plStateSts == STS_LINKERROR);
    end
  assert_lt_fatal_holds: assert property (
    fe_q && !fatalTrainingError |->
      $past(fe_le && rdi_plStateSts == STS_RESET));
  // And until RDI first reaches LinkError the LTSM keeps asking for it
  assert_lt_fatal_forces: assert property (
    fe_q && fatalTrainingError && !fe_le &&
    $past(rdi_plStateSts) != STS_LINKERROR |-> forceRdiLinkError);

  // ==========================================================================
  // Covers
  // ==========================================================================
  cover_lt_active: cover property (st == LT_ACTIVE && moved);
  cover_lt_retry: cover property (reset_exit && tries == 4'd2);
  cover_lt_retry_last: cover property (reset_exit && tries == 4'd3);
  cover_lt_fatal_episode: cover property (
    $rose(fatalTrainingError) && !up(rdi_plStateSts));
  cover_lt_fatal_cleared: cover property (fe_q && !fatalTrainingError);
  cover_lt_fatal_up: cover property (
    $rose(fatalTrainingError) && up(rdi_plStateSts));
  cover_lt_sbinit_timeout: cover property (
    st == LT_TRAINERROR && st_q == LT_SBINIT);
  cover_lt_te_resp: cover property (
    st == LT_TRAINERROR && moved && $past(te_req_done));
  cover_lt_te_timeout: cover property (
    st == LT_TRAINERROR && moved && $past(te_send_req && !te_req_done &&
                                          !te_remote));
  cover_lt_te_remote: cover property (st == LT_TRAINERROR && moved &&
                                   $past(te_remote && !te_send_req));
  cover_lt_te_back: cover property (st == LT_RESET && st_q == LT_TRAINERROR);
  cover_lt_retrain_active: cover property (
    st == LT_PHYRETRAIN && st_q == LT_ACTIVE);
  cover_lt_retrain_mbtrain: cover property (
    st == LT_PHYRETRAIN && st_q == LT_MBTRAIN);
  cover_lt_goto_speedidle: cover property (
    mbtrain_goto_valid && mbtrain_goto == GO_SPEEDIDLE);
  cover_lt_goto_txselfcal: cover property (
    mbtrain_goto_valid && mbtrain_goto == GO_TXSELFCAL);
  cover_lt_goto_repair: cover property (
    mbtrain_goto_valid && mbtrain_goto == GO_REPAIR);
  cover_lt_again_active: cover property (
    st == LT_ACTIVE && moved && $past(phy_in_retrain) == 1'b0 && was_up);
  cover_lt_start_up: cover property (
    sw_rise && up(rdi_plStateSts) && st == LT_ACTIVE);
  cover_lt_link_down: cover property (
    st == LT_TRAINERROR && moved && st_q == LT_ACTIVE &&
    $past(down(rdi_plStateSts)));
  cover_lt_track_flip: cover property (
    parked && st_q == LT_ACTIVE && $past(recalInProgress) && park_seen);
  cover_lt_paused_timer: cover property (
    paused && timed(st) && state_time != '0);
  cover_lt_linkerror_training: cover property (
    st == LT_TRAINERROR && moved && st_q == LT_MBTRAIN && !was_up &&
    $past(rdi_plStateSts == STS_LINKERROR));
  // SBINIT has no handshake, so LinkError there goes straight to TRAINERROR
  cover_lt_linkerror_sbinit: cover property (
    st == LT_TRAINERROR && moved && st_q == LT_SBINIT &&
    $past(rdi_plStateSts == STS_LINKERROR));
  cover_lt_te_hold: cover property (
    st == LT_TRAINERROR && st_q == LT_TRAINERROR &&
    rdi_plStateSts == STS_LINKERROR);

endmodule

bind LinkTrainingSMView LinkTrainingSM_checker u_checker (.*);
