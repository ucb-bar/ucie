// Checks LinkTrainingSM against the link training state machine. MBINIT,
// MBTRAIN and the D2C engines are excluded and act as unconstrained event
// sources.

module link_training_sm_fv
  import verif_cfg_pkg::*, spec_ltsm_pkg::*;
#(
  parameter int RETRY_W = 2
) (
  input logic clk,
  input logic rst,
  input logic pwrGood,
  input logic [RETRY_W-1:0] retryTrainingAmt,
  input logic swStartLinkTraining,
  input logic remoteRxTerminated,
  input logic [3:0] rdi_plStateSts,
  input logic [3:0] rdi_lpStateReq,
  input logic rdi_doRdiBringup,
  input logic rdi_stallRspReceived,
  input logic rdi_downMovePending,
  input logic [3:0] ltState,
  input logic trainingTimedout,
  input logic fatalTrainingError,
  input logic fatalIsTimeout,
  input logic forceRdiLinkError,
  input logic sidebandDown,
  input logic givenUp,
  input logic doLaneReversal,
  input logic negotiatedBy8,
  input logic [2:0] localTxFunctionalLanes,
  input logic [2:0] remoteTxFunctionalLanes,
  input logic [15:0] stuckAtLaneMask,
  input logic runtimeLinkCtrlBusyBit,
  input logic runtimeRequestForRepair,
  input logic [6:0] runtimeLaneRepairId,
  input logic injectStuckAt,
  input logic widthWrite_txValid,
  input logic widthWrite_rxValid,
  input logic widthReset,
  input logic [2:0] initWidthCode,
  input logic [2:0] linkInitWidthCode,
  input logic widthIsAsked,
  input logic widthSettled,
  input logic negotiatedPhyParamSettings_valid,
  input logic negotiatedPhyParamSettings_bits_clockMode,
  input logic negotiatedPhyParamSettings_bits_clockPhase,
  input logic scramblerReset,
  input logic recalInProgress,
  input logic sbCtrlIo_rxEn,
  input logic sbCtrlIo_allPacketsSent,
  input logic sbCtrlIo_txIdle,
  input logic [2:0] sbCtrlIo_txCount_taken,
  input logic [2:0] sbCtrlIo_txCount_left,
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
  input logic rxClkCalSendFwClkPattern,
  input logic rxClkCalSendTrkPattern,
  input logic mbCtrlIo_txValidEn,
  input logic mbCtrlIo_txTrackEn,
  input logic mbCtrlIo_txTrackPattern,
  input logic phyCtrlIo_pllLock,
  input logic [3:0] phyCtrlIo_freqSel,
  input logic phyCtrlIo_freqReq, phyCtrlIo_freqAck,
  input logic sbLaneIo_rx_valid,
  input logic [127:0] sbLaneIo_rx_bits_data,
  input logic sbLaneIo_rx_ready,
  input logic sbLaneIo_tx_valid,
  input logic sbLaneIo_tx_ready,
  input logic [127:0] sbLaneIo_tx_bits_data,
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
  input logic mbtrain_pll_lock,
  input logic mbtrain_pause,
  input logic mbtrain_resume,
  input logic [2:0] mbtrain_local,
  input logic [2:0] mbtrain_remote,
  input logic [2:0] mbtrain_new_local,
  input logic [2:0] mbtrain_new_remote,
  input logic [3:0] mbtrain_rate,
  input logic mbtrain_by8,
  input logic mbtrain_req_rx,
  input logic mbtrain_resp_rx,
  input logic mbtrain_req_tx_ready,
  input logic mbtrain_resp_tx_ready,
  input logic [7:0] d2c_tx_valid,
  input logic [7:0] d2c_rx_ready,
  input logic [7:0] d2c_start,

  // Messages sent by the engines, followed by those of both halves of MBInitSM
  // and MBTrainSM
  input logic [11:0] snd_valid,
  input logic [11:0] snd_ready,
  input logic [127:0] snd_data_0,
  input logic [127:0] snd_data_1,
  input logic [127:0] snd_data_2,
  input logic [127:0] snd_data_3,
  input logic [127:0] snd_data_4,
  input logic [127:0] snd_data_5,
  input logic [127:0] snd_data_6,
  input logic [127:0] snd_data_7,
  input logic [127:0] snd_data_8,
  input logic [127:0] snd_data_9,
  input logic [127:0] snd_data_10,
  input logic [127:0] snd_data_11,
  input logic [3:0] linkTrainingParameters_clockPhase,
  input logic [2:0] linkTrainingParameters_dataPattern,
  input logic [2:0] linkTrainingParameters_validPattern,
  input logic linkTrainingParameters_patternMode,
  input logic [15:0] linkTrainingParameters_iterationCount,
  input logic [15:0] linkTrainingParameters_idleCount,
  input logic [15:0] linkTrainingParameters_burstCount,
  input logic [15:0] linkTrainingParameters_maxErrorThreshold,
  input logic linkTrainingParameters_comparisonMode,
  input logic linkOpParamOverride,
  input logic [77:0] eng_set_0,
  input logic [77:0] eng_set_1,
  input logic [77:0] eng_set_2,
  input logic [77:0] eng_set_3,
  input logic [77:0] mbt_set_0,
  input logic [77:0] mbt_set_1,
  input logic [77:0] mbt_set_2,
  input logic [77:0] mbt_set_3,
  input logic [77:0] mbi_set_0,
  input logic [20:0] eng_out_0,
  input logic [20:0] eng_out_1,
  input logic [20:0] eng_out_2,
  input logic [20:0] eng_out_3,
  input logic [20:0] mbt_in_0,
  input logic [20:0] mbt_in_1,
  input logic [20:0] mbt_in_2,
  input logic [20:0] mbt_in_3,
  input logic [20:0] mbi_in_0,
  input logic [1:0] eng_rsp_type_0,
  input logic [1:0] eng_rsp_type_1,
  input logic [1:0] eng_rsp_type_2,
  input logic [1:0] eng_rsp_type_3,
  input logic [1:0] mbt_rsp_type_0,
  input logic [1:0] mbt_rsp_type_1,
  input logic [1:0] mbt_rsp_type_2,
  input logic [1:0] mbt_rsp_type_3,
  input logic [1:0] mbi_rsp_type_0,
  input logic mbt_rsp_done,
  input logic mbi_rsp_done,
  input logic [19:0] eng_remote_res,
  input logic [19:0] mbt_remote_res,
  input logic [50:0] pw_port_req,
  input logic [50:0] pw_c0_req,
  input logic [50:0] pw_c1_req,
  input logic [50:0] pw_c2_req,
  input logic [50:0] pw_c3_req,
  input logic [50:0] pw_c4_req,
  input logic pw_c0_complete,
  input logic pw_c1_complete,
  input logic pw_c2_complete,
  input logic pw_c3_complete,
  input logic pw_c4_complete,
  input logic [55:0] pr_port_req,
  input logic [55:0] pr_c0_req,
  input logic [55:0] pr_c1_req,
  input logic [55:0] pr_c2_req,
  input logic [55:0] pr_c3_req,
  input logic [55:0] pr_c4_req,
  input logic [19:0] pr_port_rsp,
  input logic [19:0] pr_c0_rsp,
  input logic [19:0] pr_c1_rsp,
  input logic [19:0] pr_c2_rsp,
  input logic [19:0] pr_c3_rsp,
  input logic [19:0] pr_c4_rsp,
  input logic pr_c0_done,
  input logic pr_c1_done,
  input logic pr_c2_done,
  input logic pr_c3_done,
  input logic pr_c4_done,
  input logic [3:0] trn_act,
  input logic [3:0] mbt_act,
  input logic [34:0] trn_res,
  input logic [34:0] mbt_res,
  input logic [34:0] trn_rem,
  input logic [34:0] mbt_rem,
  input logic mbt_rem_valid,
  input logic mbt_rem_ready,
  input logic [15:0] trn_edges,
  input logic [15:0] rxew_edges,
  input logic [16:0] port_remote_edges,
  input logic [16:0] rxew_remote_edges,
  input logic [3:0] trn_phase,
  input logic [3:0] rxpt_phase,
  input logic rxew_dec_valid,
  input logic rxew_dec_ready,
  input logic rxew_dec_bits,
  input logic [15:0] pin_tx_data_en,
  input logic [15:0] pin_rx_data_en,
  input logic [6:0] pin_lane_ctl,
  input logic [15:0] mbi_tx_data_en,
  input logic [15:0] mbi_rx_data_en,
  input logic [6:0] mbi_lane_ctl,
  input logic [15:0] mbt_tx_data_en,
  input logic [15:0] mbt_rx_data_en,
  input logic [6:0] mbt_lane_ctl,
  input logic [9:0] oth_valid,
  input logic [9:0] oth_ready,
  input logic [127:0] oth_data_0,
  input logic [127:0] oth_data_1,
  input logic [127:0] oth_data_2,
  input logic [127:0] oth_data_3,
  input logic [127:0] oth_data_4,
  input logic [127:0] oth_data_5,
  input logic [127:0] oth_data_6,
  input logic [127:0] oth_data_7,
  input logic [127:0] oth_data_8,
  input logic [127:0] oth_data_9,
  input logic [7:0] d2c_using,
  input logic mbinit_pw_using,
  input logic mbinit_pr_using,

  // Packet claim of each sideband client, in the LTSM's order, and both
  // halves of MBInitSM and MBTrainSM
  input logic [15:0] sb_claims,
  input logic mbinit_req_rx,
  input logic mbinit_resp_rx,
  input logic mbinit_req_rx_ready,
  input logic mbinit_rsp_rx_ready,
  input logic mbtrain_req_rx_ready,
  input logic mbtrain_rsp_rx_ready,
  input logic mbtrain_act_valid,
  input logic mbtrain_act_ready,
  input logic mbtrain_res_valid,
  input logic mbtrain_res_ready,
  input logic [3:0] d2c_rsp_done,
  input logic txew_dec_valid,
  input logic txew_dec_ready,
  input logic txew_dec_bits,
  input logic phyTrainIo_action_bits_testKind,
  input logic phyTrainIo_eyeDecision_valid,
  input logic phyTrainIo_eyeDecision_ready,
  input logic phyTrainIo_eyeDecision_bits_target,
  input logic phyTrainIo_eyeDecision_bits_kind,
  input logic [3:0] mbtrain_req_start,
  input logic [3:0] mbtrain_rsp_start,
  input logic mbinit_d2c_req_start,
  input logic mbinit_d2c_rsp_start,
  input logic te_send_req,
  input logic te_req_done,
  input logic te_remote,
  input logic te_wake,
  input logic sb_raw_parity_error,
  input logic sb_init_parity_error,
  input logic sb_raw_route_error,
  input logic sb_init_route_error,
  input logic te_send_resp,
  input logic te_resp_done,
  input logic prt_start,
  input logic prt_done,
  input logic prt_req_rx_valid,
  input logic prt_rsp_rx_valid,
  input logic [2:0] prt_resolved,
  input logic phy_in_retrain,
  input logic sub_reset,
  input logic [9:0] left_out_reset,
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
  input logic phyTrainIo_remoteResult_ready,
  input logic [23:0] residencyTimeout,
  input logic [23:0] handshakeTimeout,
  input logic [23:0] resetMin,
  input logic [23:0] phyTrainIo_residencyLeft,
  input logic localPhyParamSettings_valid,
  input logic [3:0] localPhyParamSettings_bits_maxDataRate,
  input logic localPhyParamSettings_bits_sbFeatExt,
  input logic [4:0] localPhyParamSettings_bits_voltageSwing,
  input logic localPhyParamSettings_bits_clockMode,
  input logic localPhyParamSettings_bits_clockPhase,
  input logic localPhyParamSettings_bits_ucieSx8,
  input logic localPhyParamSettings_bits_txAdjRuntime,
  input logic [1:0] localPhyParamSettings_bits_moduleId,
  input logic mbtrain_sw_valid,
  input logic [2:0] mbtrain_sw_degrade,

  // High if MBTRAIN.REPAIR uses the local Lanes that software selected (see
  // mbtrain)
  input logic mbtrain_lanes_asked,

  // Remote die named every Lane, so the local Receiver takes the Lanes the
  // local die names
  input logic mbtrain_rx_follows,
  input logic [2:0] retrain_local_enc,
  input logic retrain_remote_valid,
  input logic [2:0] retrain_remote_enc,
  input logic [2:0] retrain_resolved,
  input logic mbinit_loc_valid,
  input logic [15:0] mbinit_loc_bits,
  input logic [2:0] mbinit_width_code,
  input logic pr_c0_valid,
  input logic pr_c1_valid,
  input logic pr_c2_valid,
  input logic pr_c3_valid,
  input logic pr_c4_valid,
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
  input logic pr_c0_resp_ready,
  input logic pr_c1_req_ready,
  input logic pr_c1_resp_ready,
  input logic pr_c2_req_ready,
  input logic pr_c2_resp_ready,
  input logic pr_c3_req_ready,
  input logic pr_c3_resp_ready,
  input logic pr_c4_req_ready,
  input logic pr_c4_resp_ready,
  input logic patternReaderIo_req_valid,
  input logic patternReaderIo_done,
  input logic [1:0] patternReaderIo_req_bits_patternType,
  input logic patternReaderIo_req_bits_comparisonMode,
  input logic patternReaderIo_req_bits_doConsecutiveCount,
  input logic patternReaderIo_req_bits_burstMode,
  input logic [15:0] patternReaderIo_req_bits_patternUi,
  input logic patternWriterIo_req_valid,
  input logic patternWriterIo_req_ready,
  input logic [1:0] patternWriterIo_req_bits_patternType,
  input logic patternWriterIo_resp_complete,
  input logic patternStopping,
  input logic patternSending,
  input logic clockAndTrackRun,
  input logic mbi_pattern_sending,
  input logic patternReaderIo_req_ready,
  input logic repairClkBypass, mbinit_rx_clk_req, mbinit_rx_clk_settled,
  input logic phyCtrlIo_rxClkFromTxQReq, phyCtrlIo_rxClkFromTxQAck,
  input logic patternReaderIo_resp_valid,
  input logic patternReaderIo_resp_ready,
  input logic [2:0] mbinit_apply_tx,
  input logic [2:0] mbinit_apply_rx,
  input logic mbinit_pause,
  input logic mbinit_resume,
  input logic phyTrainIo_cap4GT,
  input logic phyTrainIo_txHold,
  input logic [4:0] currentState,
  input logic [1:0] negotiatedPhyParamSettings_bits_moduleId,
  input logic [4:0] negotiatedPhyParamSettings_bits_voltageSwing,
  input logic [3:0] negotiatedPhyParamSettings_bits_maxDataRate,
  input logic negotiatedPhyParamSettings_bits_ucieSx8,
  input logic negotiatedPhyParamSettings_bits_sbFeatExt,
  input logic [3:0] phyTrainIo_speedMode,
  input logic [15:0] rxLaneMask,
  input logic [2:0] widthWrite_txCode,
  input logic [2:0] widthWrite_rxCode,
  input logic [2:0] patternReaderIo_remoteFuncLanes,
  input logic sbCtrlIo_rxTxMode,
  input logic sbCtrlIo_sbReset,
  input logic sbCtrlIo_freezeAcceptingPackets,
  input logic trainingPaused,
  input logic resumeTrainingDone,
  input logic resumeTrainingPending,
  input logic [3:0] mbtrain_freq,
  input logic clearRuntimeLinkCtrlBusyBit,
  input logic mbt_link_test_tried,
  input logic [7:0] pass_out_port,
  input logic [7:0] pass_out_src,
  input logic [17:0] pass_in_port,
  input logic [17:0] pass_in_dst,
  input logic [11:0] rcv_valid,
  input logic [127:0] rcv_data_0,
  input logic [127:0] rcv_data_1,
  input logic [127:0] rcv_data_2,
  input logic [127:0] rcv_data_3,
  input logic [127:0] rcv_data_4,
  input logic [127:0] rcv_data_5,
  input logic [127:0] rcv_data_6,
  input logic [127:0] rcv_data_7,
  input logic [127:0] rcv_data_8,
  input logic [127:0] rcv_data_9,
  input logic [127:0] rcv_data_10,
  input logic [127:0] rcv_data_11,
  input logic [3:0] eng_rx_hold,
  input logic [15:0] rsp0_lane_mask,
  input logic [15:0] rsp1_lane_mask,
  input logic [15:0] req3_lane_mask,
  input logic rsp0_detect,
  input logic phyTrainIo_rxHold,
  input logic remoteAdvertisedClockPhase
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Sub-state codes of MBInitSM and MBTrainSM, in RTL order. Each requester
  // engine returns to MBTrainSM done, a result valid flag and the result. The
  // done flags of the engines are in the order of d2c_start. The result holds
  // the valid flags, the 16 data Lanes, the combined flag with its valid flag
  // and the Valid Lane.
  localparam int DONE_BIT = 20, RESULT_VALID_BIT = 19;
  logic [3:0][20:0] engine_outputs, mbtrain_inputs;
  assign engine_outputs = {eng_out_3, eng_out_2, eng_out_1, eng_out_0};
  assign mbtrain_inputs = {mbt_in_3, mbt_in_2, mbt_in_1, mbt_in_0};
  wire [3:0] mbinit_local_rate = mbinit_loc_bits[10:7];
  wire mbinit_local_sfes = mbinit_loc_bits[3];
  wire [3:0] mbinit_negotiated_rate = mbinit_negotiated_bits[10:7];
  wire mbinit_negotiated_x8 = mbinit_negotiated_bits[4];
  wire mbinit_d2c_req_done = mbi_in_0[DONE_BIT];
  logic [7:0] d2c_done;
  logic [3:0] mbtrain_req_done, mbtrain_req_result_valid;
  always_comb begin
    for (int i = 0; i < 4; i++) begin
      d2c_done[2*i] = engine_outputs[i][DONE_BIT];
      d2c_done[2*i+1] = d2c_rsp_done[i];
      mbtrain_req_done[i] = mbtrain_inputs[i][DONE_BIT];
      mbtrain_req_result_valid[i] = mbtrain_inputs[i][RESULT_VALID_BIT];
    end
  end

  localparam logic [2:0] MBINIT_REVERSALMB = 3'd4, MBINIT_REPAIRMB = 3'd5,
                         MBINIT_LAST_SUBSTATE = 3'd6;
  localparam logic [3:0] MBTRAIN_TOPHYRETRAIN = 4'd13,
      MBTRAIN_TOLINKINIT = 4'd14;
  localparam logic [3:0] MBTRAIN_TXSELFCAL = 4'd3;
  localparam logic [3:0] MBTRAIN_RXCLKCAL = 4'd4, MBTRAIN_LINKSPEED = 4'd11,
    MBTRAIN_REPAIR = 4'd12;
  localparam logic [1:0] GOTO_SPEEDIDLE = 2'd0, GOTO_TXSELFCAL = 2'd1,
                         GOTO_REPAIR = 2'd2;
  localparam logic [3:0] REQ_NOP = 4'b0000, REQ_ACTIVE = 4'b0001,
                         REQ_L1 = 4'b0100, REQ_L2 = 4'b1000,
                         REQ_LINKRESET = 4'b1001, REQ_RETRAIN = 4'b1011,
                         REQ_DISABLED = 4'b1100;
  localparam logic [3:0] STATUS_RESET = 4'b0000, STATUS_ACTIVE = 4'b0001,
                         STATUS_PMNAK = 4'b0011, STATUS_L1 = 4'b0100,
                         STATUS_L2 = 4'b1000, STATUS_LINKRESET = 4'b1001,
                         STATUS_LINKERROR = 4'b1010, STATUS_RETRAIN = 4'b1011,
                         STATUS_DISABLED = 4'b1100;
  localparam logic [63:0] SBINIT_CLOCK_PATTERN = 64'h5555_5555_5555_5555;
  localparam int STATE_TIMEOUT_CYCLES = STATE_TIMEOUT;

  wire [3:0] ltsm_state = ltState;
  wire in_mbinit = ltsm_state == LT_MBINIT;
  wire in_mbtrain_state = ltsm_state == LT_MBTRAIN;
  wire [15:0] tx_data_en = {
    mbCtrlIo_txDataEn_15, mbCtrlIo_txDataEn_14, mbCtrlIo_txDataEn_13,
    mbCtrlIo_txDataEn_12, mbCtrlIo_txDataEn_11, mbCtrlIo_txDataEn_10,
    mbCtrlIo_txDataEn_9, mbCtrlIo_txDataEn_8, mbCtrlIo_txDataEn_7,
    mbCtrlIo_txDataEn_6, mbCtrlIo_txDataEn_5, mbCtrlIo_txDataEn_4,
    mbCtrlIo_txDataEn_3, mbCtrlIo_txDataEn_2, mbCtrlIo_txDataEn_1,
    mbCtrlIo_txDataEn_0};

  // States with an 8 ms timeout
  function automatic logic has_state_timeout(logic [3:0] s);
    return s inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN, LT_LINKINIT,
                     LT_PHYRETRAIN};
  endfunction

  // Active, its PMNAK substate and Retrain, the states in which a Link is up
  function automatic logic is_link_up_status(logic [3:0] rdi_state);
    return rdi_state inside {STATUS_ACTIVE, STATUS_PMNAK, STATUS_RETRAIN};
  endfunction

  function automatic logic is_down_status(logic [3:0] rdi_state);
    return rdi_state inside {STATUS_LINKRESET, STATUS_DISABLED,
        STATUS_LINKERROR};
  endfunction

  function automatic logic [1:0] substate_of_encoding(logic [2:0] e);
    case (e)
      3'b001: return GOTO_TXSELFCAL;
      3'b100: return GOTO_REPAIR;
      default: return GOTO_SPEEDIDLE;
    endcase
  endfunction

  /////////////////
  // Model state //
  /////////////////
  logic first_cycle;
  logic [3:0] ltsm_state_q;
  always_ff @(posedge clk) begin
    first_cycle <= rst;
    ltsm_state_q <= rst ? LT_RESET : ltsm_state;
  end
  wire state_changed = ltsm_state != ltsm_state_q;

  // State timer. A state change, a sub-state change or a Stall restarts the
  // timer, and a pause holds it. A Stall counts in every state that has a
  // timeout, including a Stall that answers an RDI request, as in LINKINIT.
  wire substate_paused = mbinit_paused || mbtrain_paused;
  wire timer_restart = (ltsm_state == LT_MBINIT && (mbinit_step ||
      mbinit_stall)) ||
              (ltsm_state == LT_MBTRAIN && (mbtrain_step || mbtrain_stall)) ||
              (has_state_timeout(ltsm_state) && rdi_stallRspReceived);
  logic [23:0] state_cycles_q;
  wire [23:0] state_cycles = state_changed ? 24'd0 : state_cycles_q;
  always_ff @(posedge clk) begin
    if (rst || timer_restart) state_cycles_q <= '0;
    else if (has_state_timeout(ltsm_state) && !substate_paused &&
        state_cycles != '1) begin
      state_cycles_q <= state_cycles + 24'd1;
    end else begin
      state_cycles_q <= state_cycles;
    end
  end

  // Residency timeout programmed by software, in cycles. 0 means no
  // timeout. The handshake has a separate timeout. Software may change either
  // timeout at any time.
  wire [23:0] residency_timeout_cycles = residencyTimeout;
  wire residency_timer_expired = residency_timeout_cycles != '0 &&
      state_cycles >= residency_timeout_cycles;

  sideband_tx_count_props #(.COUNTER_IS_DUT(1'b0)) u_tx_count (
    .clk, .rst, .takes(sbLaneIo_tx_valid && sbLaneIo_tx_ready), .leaves(1'b0),
    .taken(sbCtrlIo_txCount_taken), .left(sbCtrlIo_txCount_left));

  // TRAINERROR handshake timer, which no pause stops. The remote die has
  // the whole timeout, so the timer starts when the last bit of the request has
  // left the die.
  wire te_req_accepted = oth_valid[4] && oth_ready[4];
  logic te_req_accepted_seen, te_req_pending;
  logic [23:0] te_cycles_since_req_sent;
  sideband_tx_way_model u_te_way (
    .clk, .rst, .gives(te_req_accepted), .taken(sbCtrlIo_txCount_taken),
    .left(sbCtrlIo_txCount_left), .word_pending(te_req_pending));
  always_ff @(posedge clk) begin
    te_req_accepted_seen <= !rst && te_send_req && (te_req_accepted_seen ||
        te_req_accepted);
    if (rst || !te_send_req || !te_req_accepted_seen || te_req_pending) begin
      te_cycles_since_req_sent <= '0;
    end else if (te_cycles_since_req_sent != '1) begin
      te_cycles_since_req_sent <= te_cycles_since_req_sent + 24'd1;
    end
  end
  wire te_timer_expired = handshakeTimeout != '0 &&
      te_cycles_since_req_sent >= handshakeTimeout;

  // Cycles spent in RESET, and whether the minimum time has been met. After the
  // minimum has been met, a raised minimum applies from the next RESET.
  logic [23:0] cycles_in_reset;
  logic min_reset_time_met;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state != LT_RESET) begin
      cycles_in_reset <= '0;
      min_reset_time_met <= 1'b0;
    end else begin
      if (cycles_in_reset != '1) cycles_in_reset <= cycles_in_reset + 24'd1;
      if (cycles_in_reset >= resetMin) min_reset_time_met <= 1'b1;
    end
  end

  // Training is triggered by a Start write, by the Adapter's NOP to Active
  // transition in Reset, or by an SBINIT pattern from the remote die in RESET.
  // The Adapter's NOP counts only if RDI reported Reset in the same cycle, so
  // an earlier NOP requests nothing.
  logic sw_start_q, adapter_nop_in_reset_q;
  always_ff @(posedge clk) begin
    sw_start_q <= rst ? 1'b0 : swStartLinkTraining;
    adapter_nop_in_reset_q <= !rst && rdi_plStateSts == STATUS_RESET &&
                              rdi_lpStateReq == REQ_NOP;
  end
  wire sw_start_rose = swStartLinkTraining && !sw_start_q;
  wire adapter_trigger = rdi_plStateSts == STATUS_RESET &&
      adapter_nop_in_reset_q &&
                         rdi_lpStateReq == REQ_ACTIVE;
  wire local_trigger = sw_start_rose || adapter_trigger;

  // Remote trigger is two consecutive SBINIT patterns, both received while
  // RDI is not in a down state
  wire rdi_down = rdi_plStateSts inside {STATUS_LINKERROR, STATUS_LINKRESET,
                                         STATUS_DISABLED};
  logic rdi_down_q, sideband_pattern_seen;
  wire sideband_pattern_received = ltsm_state == LT_RESET &&
      sbLaneIo_rx_valid &&
                                   sbLaneIo_rx_bits_data[63:0] ==
                                       SBINIT_CLOCK_PATTERN;
  wire sideband_trigger = sideband_pattern_received && sideband_pattern_seen &&
      !rdi_down;
  always_ff @(posedge clk) begin
    rdi_down_q <= !rst && rdi_down;
    if (rst || ltsm_state != LT_RESET || rdi_down) begin
      sideband_pattern_seen <= 1'b0;
    end else if (sbLaneIo_rx_valid) begin
      sideband_pattern_seen <= sideband_pattern_received;
    end
  end
  wire training_trigger = local_trigger || sideband_trigger;
  wire reset_exit = ltsm_state == LT_SBINIT && ltsm_state_q == LT_RESET;

  // TRAINERROR entered from RESET, in which the sideband is not yet up
  logic te_from_reset_q;
  wire te_from_reset = ltsm_state == LT_TRAINERROR &&
      (ltsm_state_q == LT_RESET || te_from_reset_q);
  always_ff @(posedge clk) te_from_reset_q <= !rst && te_from_reset;
  wire sideband_is_down = ltsm_state == LT_RESET || te_from_reset;

  // TRAINERROR entered from SBINIT, before the sideband could carry a packet
  logic te_from_sbinit_q;
  wire te_from_sbinit = ltsm_state == LT_TRAINERROR &&
      (ltsm_state_q == LT_SBINIT || te_from_sbinit_q);
  always_ff @(posedge clk) te_from_sbinit_q <= !rst && te_from_sbinit;
  wire sideband_is_raw = sideband_is_down || ltsm_state == LT_SBINIT ||
      te_from_sbinit;
  logic sbinit_done_seen;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state == LT_RESET) sbinit_done_seen <= 1'b0;
    else if (ltsm_state_q == LT_SBINIT && ltsm_state == LT_MBINIT) begin
      sbinit_done_seen <= 1'b1;
    end
  end

  logic link_up_seen;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state == LT_RESET) link_up_seen <= 1'b0;
    else if (ltsm_state == LT_ACTIVE) link_up_seen <= 1'b1;
  end

  wire track_parked = ltsm_state == LT_ACTIVE && !recalInProgress;

  // Tuner aborts training, which is permitted only in MBINIT and MBTRAIN
  // while neither sub-state machine is paused
  wire tuner_fail = phyTrainIo_fail &&
      ltsm_state inside {LT_MBINIT, LT_MBTRAIN} &&
                    !substate_paused;

  // Remote die must answer each local recalibration pattern req within the
  // handshake timeout. A req without a response by then is an error. Leaving
  // ACTIVE replaces a pending init req with the done req, and a flow ends when
  // the Link goes down or ACTIVE is re-entered. The adjust req may remain
  // unanswered.
  localparam logic [4:0] OPCODE_MESSAGE = 5'b10010;
  localparam logic [7:0] TRACK_REQ = 8'hD5, TRACK_RESP = 8'hDA;
  localparam logic [7:0] TRACK_INIT = 8'h00, TRACK_DONE = 8'h01;
  function automatic logic is_track(
      logic [127:0] packet_bits, logic [7:0] code, logic [7:0] subcode);
    return packet_bits[4:0] == OPCODE_MESSAGE && packet_bits[21:14] == code &&
        packet_bits[39:32] == subcode;
  endfunction
  wire recal_req_accepted = oth_valid[8] && oth_ready[8];
  wire recal_link_gone = ltsm_state inside {LT_RESET, LT_TRAINERROR};
  logic recal_init_req_pending, recal_done_req_pending;
  logic [23:0] recal_cycles_since_req_sent;
  logic recal_req_in_transit;
  sideband_tx_way_model u_rq_way (
    .clk, .rst, .gives(recal_req_accepted), .taken(sbCtrlIo_txCount_taken),
    .left(sbCtrlIo_txCount_left), .word_pending(recal_req_in_transit));
  always_ff @(posedge clk) begin
    if (rst || recal_link_gone) begin
      {recal_init_req_pending, recal_done_req_pending} <= '0;
    end else begin
      if (recal_req_accepted && is_track(oth_data_8, TRACK_REQ, TRACK_INIT)) begin
        recal_init_req_pending <= 1'b1;
      end else if (ltsm_state != LT_ACTIVE || sbLaneIo_rx_valid &&
               is_track(sbLaneIo_rx_bits_data, TRACK_RESP, TRACK_INIT)) begin
        recal_init_req_pending <= 1'b0;
      end
      if (recal_req_accepted && is_track(oth_data_8, TRACK_REQ, TRACK_DONE)) begin
        recal_done_req_pending <= 1'b1;
      end else if (ltsm_state == LT_ACTIVE && ltsm_state_q != LT_ACTIVE ||
          sbLaneIo_rx_valid &&
               is_track(sbLaneIo_rx_bits_data, TRACK_RESP, TRACK_DONE)) begin
        recal_done_req_pending <= 1'b0;
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst || recal_req_accepted || recal_req_in_transit) begin
      recal_cycles_since_req_sent <= '0;
    end else if (recal_cycles_since_req_sent != '1) begin
      recal_cycles_since_req_sent <= recal_cycles_since_req_sent + 24'd1;
    end
  end
  wire recal_timer_expired = (recal_init_req_pending ||
      recal_done_req_pending) && !recal_link_gone &&
    handshakeTimeout != '0 && recal_cycles_since_req_sent >= handshakeTimeout;
  wire local_error = trainingTimedout || mbinit_error || mbtrain_error ||
                     tuner_fail || recal_timer_expired;

  // Training has been given up because of a timeout, an error or a TRAINERROR
  // handshake, and is assigned below with local_error_pending. MBTrainSM counts
  // its own error one cycle later, so the signal given to MBTrainSM excludes
  // that error in the cycle of the error.
  logic training_given_up, mbtrain_given_up;

  /////////////////
  // Assumptions //
  /////////////////
  // RDI status uses only its codes and follows the state diagram, and LinkError
  // is left only for Reset, as rdi_controller proves
  rdi_status_props #(.RDI_IS_DUT(1'b0), .HAS_POWER_STATES(1'b0)) u_rdi_sts (
    .clk, .rst, .rdi_state(rdi_plStateSts));

  // After the LTSM requests LinkError from another state, LinkError is the next
  // status after Active.PMNAK, as rdi_controller proves
  // (`assert_rdi_ctrl_linkerror_is_next_state`)
  wire rdi_status_changed = rdi_plStateSts != $past(rdi_plStateSts) &&
    !(rdi_plStateSts inside {STATUS_ACTIVE, STATUS_PMNAK} &&
      $past(rdi_plStateSts inside {STATUS_ACTIVE, STATUS_PMNAK}));
  wire link_error_requested = forceRdiLinkError &&
      rdi_plStateSts != STATUS_LINKERROR;
  logic link_error_pending;
  always_ff @(posedge clk) begin
    if (rst) begin
      link_error_pending <= 1'b0;
    end else begin
      link_error_pending <= link_error_requested ||
          link_error_pending && !rdi_status_changed;
    end
  end

  assume_link_training_rdi_link_error_first: assume property (
      rdi_status_changed && $past(link_error_requested || link_error_pending) |->
        rdi_plStateSts == STATUS_LINKERROR
  );

  // RDI leaves Reset for Active only on a trained Link that is still up, as
  // rdi_controller proves (`assert_rdi_ctrl_reset_to_active_only_trained`)
  logic linkinit_seen_since_down;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state inside {LT_RESET, LT_TRAINERROR}) begin
      linkinit_seen_since_down <= 1'b0;
    end else if (ltsm_state == LT_LINKINIT) linkinit_seen_since_down <= 1'b1;
  end

  assume_link_training_rdi_active_only_trained: assume property (
      rdi_plStateSts == STATUS_ACTIVE && $past(rdi_plStateSts) == STATUS_RESET |->
        $past(ltsm_state == LT_LINKINIT ||
              linkinit_seen_since_down &&
                  !(ltsm_state inside {LT_RESET, LT_TRAINERROR}))
  );

  // RDI leaves Retrain for Active only after LINKINIT has occurred in the same
  // Retrain, as rdi_controller proves
  // (`assert_rdi_ctrl_retrain_to_active_only_trained`)
  logic linkinit_seen_in_retrain;
  wire in_linkinit_during_retrain = rdi_plStateSts == STATUS_RETRAIN &&
      ltsm_state == LT_LINKINIT;
  always_ff @(posedge clk) begin
    if (rst) begin
      linkinit_seen_in_retrain <= 1'b0;
    end else begin
      linkinit_seen_in_retrain <= rdi_plStateSts == STATUS_RETRAIN &&
                                       (linkinit_seen_in_retrain ||
                                           in_linkinit_during_retrain);
    end
  end

  assume_link_training_rdi_active_only_retrained: assume property (
      rdi_plStateSts == STATUS_ACTIVE &&
          $past(rdi_plStateSts) == STATUS_RETRAIN |->
        $past(linkinit_seen_in_retrain || in_linkinit_during_retrain)
  );

  // RDI leaves a down state for Reset only after the current Link has ended, so
  // the LTSM was in RESET or TRAINERROR while RDI was down, as rdi_controller
  // proves (`assert_rdi_ctrl_link_gone_before_down_exit`)
  logic link_gone_in_down_seen;
  wire link_gone_while_down = is_down_status(rdi_plStateSts) &&
    (link_gone_in_down_seen || ltsm_state inside {LT_RESET, LT_TRAINERROR});
  always_ff @(posedge clk) begin
    if (rst) link_gone_in_down_seen <= 1'b0;
    else link_gone_in_down_seen <= link_gone_while_down;
  end

  assume_link_training_rdi_down_left_after_link_gone: assume property (
      rdi_plStateSts == STATUS_RESET && $past(is_down_status(rdi_plStateSts)) |->
        $past(link_gone_while_down)
  );

  // Remote die answers a recalibration req only after receiving the req
  assume_link_training_recal_init_resp_needs_req: assume property (
      sbLaneIo_rx_valid && ltsm_state == LT_ACTIVE &&
      is_track(sbLaneIo_rx_bits_data, TRACK_RESP, TRACK_INIT) |->
          recal_init_req_pending
  );

  assume_link_training_recal_done_resp_needs_req: assume property (
      sbLaneIo_rx_valid && !recal_link_gone &&
      is_track(sbLaneIo_rx_bits_data, TRACK_RESP, TRACK_DONE) |->
          recal_done_req_pending
  );

  // The Adapter requests only defined codes, which is an obligation of the
  // Adapter
  assume_link_training_state_req_defined: assume property (
      rdi_lpStateReq inside {REQ_NOP, REQ_ACTIVE, REQ_L1, REQ_L2,
                             REQ_LINKRESET, REQ_RETRAIN, REQ_DISABLED}
  );

  // Target Link Width is x16 or x8, as a Logical Lane Map code, which is an
  // obligation of the register block within scope
  assume_link_training_target_width_x16_or_x8: assume property (
      initWidthCode inside {3'b011, 3'b001}
  );

  // Within scope software sets at most 32 GT/s, and UcieRegBridge ties SFES to
  // 0 because Management Transport is unsupported. Both are obligations of the
  // register block.
  assume_link_training_settings_within_scope: assume property (
      localPhyParamSettings_bits_maxDataRate <= 4'h5 &&
      !localPhyParamSettings_bits_sbFeatExt
  );

  // MBInitSM and MBTrainSM report only defined sub-states and drive nothing in
  // reset, through their props (`assume_mbinit_to_ltsm_state_code_defined`,
  // `assume_mbinit_to_ltsm_outputs_low_in_reset`,
  // `assume_mbtrain_to_ltsm_state_code_defined`,
  // `assume_mbtrain_to_ltsm_outputs_low_in_reset`). d2c_quiet_props makes the
  // engines quiet in reset.

  assume_link_training_tuner_rate_cap_held: assume property (
      ltsm_state != LT_RESET && $past(ltsm_state) != LT_RESET |->
          $stable(phyTrainIo_cap4GT)
  );

  // Reader clients request only the window kinds that the reader accepts,
  // as mbinit and d2c_engines prove, and the LTSM forwards the request of one
  // client unchanged
  pattern_reader_request_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c0 (
    .clk, .rst, .req_valid(pr_c0_valid), .req_type(pr_c0_req[55:54]),
    .req_aggregate(pr_c0_req[53]), .req_consecutive(pr_c0_req[36]),
    .req_burst(pr_c0_req[35]), .req_ui(pr_c0_req[34:19]));
  pattern_reader_request_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c1 (
    .clk, .rst, .req_valid(pr_c1_valid), .req_type(pr_c1_req[55:54]),
    .req_aggregate(pr_c1_req[53]), .req_consecutive(pr_c1_req[36]),
    .req_burst(pr_c1_req[35]), .req_ui(pr_c1_req[34:19]));
  pattern_reader_request_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c2 (
    .clk, .rst, .req_valid(pr_c2_valid), .req_type(pr_c2_req[55:54]),
    .req_aggregate(pr_c2_req[53]), .req_consecutive(pr_c2_req[36]),
    .req_burst(pr_c2_req[35]), .req_ui(pr_c2_req[34:19]));
  pattern_reader_request_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c3 (
    .clk, .rst, .req_valid(pr_c3_valid), .req_type(pr_c3_req[55:54]),
    .req_aggregate(pr_c3_req[53]), .req_consecutive(pr_c3_req[36]),
    .req_burst(pr_c3_req[35]), .req_ui(pr_c3_req[34:19]));
  pattern_reader_request_props #(.CLIENT_IS_DUT(1'b0)) u_pr_c4 (
    .clk, .rst, .req_valid(pr_c4_valid), .req_type(pr_c4_req[55:54]),
    .req_aggregate(pr_c4_req[53]), .req_consecutive(pr_c4_req[36]),
    .req_burst(pr_c4_req[35]), .req_ui(pr_c4_req[34:19]));
  pattern_reader_request_props #(.CLIENT_IS_DUT(1'b1)) u_pr_out (
    .clk, .rst, .req_valid(patternReaderIo_req_valid),
    .req_type(patternReaderIo_req_bits_patternType),
    .req_aggregate(patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(patternReaderIo_req_bits_doConsecutiveCount),
    .req_burst(patternReaderIo_req_bits_burstMode),
    .req_ui(patternReaderIo_req_bits_patternUi));

  // Reader window runs from the accepted request to the accepted response, or
  // until done is deasserted, as pattern_reader_cross counts windows. RESET
  // also ends a window. The reader decodes the remote lane code with the x8
  // setting, so both are stable during a window, as pattern_reader_cross and
  // pattern_reader assume.
  logic reader_window_open, reader_done_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {reader_window_open, reader_done_seen} <= '0;
    else if (patternReaderIo_req_valid && patternReaderIo_req_ready) begin
      {reader_window_open, reader_done_seen} <= 2'b10;
    end else if (patternReaderIo_resp_valid && patternReaderIo_resp_ready ||
             sub_reset || reader_done_seen && !patternReaderIo_done) begin
      {reader_window_open, reader_done_seen} <= '0;
    end else if (reader_window_open && patternReaderIo_done) begin
      reader_done_seen <= 1'b1;
    end
  end

  logic writer_run_open;

  // MBInitSM as mbinit proves it, and the obligations of the LTSM towards
  // MBInitSM
  mbinit_to_ltsm_props #(.MBINIT_IS_DUT(1'b0)) u_mbinit (
    .clk, .rst(rst || sub_reset), .start(mbinit_start), .done(mbinit_done),
    .error(mbinit_error), .step(mbinit_step), .stall(mbinit_stall),
    .substate_paused(mbinit_paused), .width_valid(mbinit_width_valid),
    .state(mbinit_state), .interop_fail(mbinit_interop_fail),
    .reversal(mbinit_reversal), .negotiated(mbinit_negotiated),
    .neg_bits(mbinit_negotiated_bits), .adv_phase(mbinit_adv_phase),
    .x8_negotiated(mbinit_negotiated_x8), .tx_code(mbinit_apply_tx),
    .rx_code(mbinit_apply_rx), .d2c_requester_start(mbinit_d2c_req_start),
    .d2c_requester_done(mbinit_d2c_req_done),
        .d2c_responder_start(mbinit_d2c_rsp_start),
    .d2c_responder_pattern(mbi_rsp_type_0),
    .using_writer(mbinit_pw_using), .using_reader(mbinit_pr_using),
    .pw_req_accepted(pw_c0_valid &&
        pw_c0_req_ready), .pw_pattern_type(pw_c0_req[50:49]),
    .writer_pending(writer_run_open && mbinit_pw_using),
    .loc_rate(mbinit_local_rate),
    .negotiated_rate(mbinit_negotiated_rate),
    .sideband_rx_valid(ltsm_state == LT_MBINIT && sbLaneIo_rx_valid),
    .sideband_rx_data(sbLaneIo_rx_bits_data),
        .req_rx_ready(mbinit_req_rx_ready),
    .rsp_rx_ready(mbinit_rsp_rx_ready), .clk_bypass(repairClkBypass),
    .clk_req(mbinit_rx_clk_req), .clk_settled(mbinit_rx_clk_settled),
    .pr_window_req(pr_c0_valid), .pr_window_accepted(pr_c0_valid &&
        pr_c0_req_ready),
    .pr_window_open(reader_window_open));
  ltsm_to_mbinit_props #(.LTSM_IS_DUT(1'b1)) u_to_mbinit (
    .clk, .rst(rst || sub_reset), .start(mbinit_start),
    .loc_valid(mbinit_loc_valid), .local_param_bits(mbinit_loc_bits),
    .width_code(mbinit_width_code), .loc_rate(mbinit_local_rate),
    .loc_sfes(mbinit_local_sfes), .pause_after_param(mbinit_pause),
    .pause_resume(mbinit_resume), .in_repairclk(mbinit_state == 3'd2),
    .clk_settled(mbinit_rx_clk_settled));

  // MBTrainSM as mbtrain proves it, and the obligations of the LTSM towards
  // MBTrainSM
  mbtrain_to_ltsm_props #(.MBTRAIN_IS_DUT(1'b0)) u_mbtrain (
    .clk, .rst(rst || sub_reset), .in_mbtrain(ltsm_state == LT_MBTRAIN),
    .start(mbtrain_start), .live(!mbtrain_given_up), .done(mbtrain_done),
    .goto_valid(mbtrain_goto_valid), .goto(mbtrain_goto),
    .step(mbtrain_step), .stall(mbtrain_stall),
    .substate_paused(mbtrain_paused), .freq_valid(mbtrain_freq_valid),
    .freq(mbtrain_freq), .pll_lock(mbtrain_pll_lock), .max_rate(mbtrain_rate),
    .clear_retrain(mbtrain_clear_retrain), .clear_busy(mbt_link_test_tried),
    .tx_width_valid(mbtrain_tx_width),
    .rx_width_valid(mbtrain_rx_width), .error(mbtrain_error),
    .state(mbtrain_state), .phy_in_retrain,
    .fwclk(rxClkCalSendFwClkPattern), .trk(rxClkCalSendTrkPattern),
    .local_lanes(mbtrain_local), .remote_lanes(mbtrain_remote),
    .new_local_map(mbtrain_new_local), .new_remote_map(mbtrain_new_remote),
    .x8_negotiated(mbtrain_by8), .req_start(mbtrain_req_start),
    .req_done(mbtrain_req_done), .responder_start(mbtrain_rsp_start),
    .responder_pattern({mbt_rsp_type_3, mbt_rsp_type_2, mbt_rsp_type_1,
                        mbt_rsp_type_0}),
    .sideband_rx_valid(mbtrain_req_rx),
        .sideband_rx_data(sbLaneIo_rx_bits_data),
    .req_rx_ready(mbtrain_req_rx_ready), .rsp_rx_ready(mbtrain_rsp_rx_ready));
  ltsm_to_mbtrain_props #(.LTSM_IS_DUT(1'b1)) u_to_mbtrain (
    .clk, .rst(rst || sub_reset), .in_mbtrain(ltsm_state == LT_MBTRAIN),
    .start(mbtrain_start), .live(!training_given_up), .done(mbtrain_done),
    .state(mbtrain_state), .goto_valid(mbtrain_goto_valid),
    .goto(mbtrain_goto),
    .phy_in_retrain, .clear_retrain(mbtrain_clear_retrain),
    .pause(mbtrain_pause), .pause_resume(mbtrain_resume),
    .local_lanes(mbtrain_local), .remote_lanes(mbtrain_remote),
    .tx_width_valid(mbtrain_tx_width), .new_local_map(mbtrain_new_local),
    .rx_width_valid(mbtrain_rx_width), .new_remote_map(mbtrain_new_remote),
    .max_rate(mbtrain_rate), .x8_negotiated(mbtrain_by8),
    .degrade_target_valid(mbtrain_sw_valid), .sw_degrade(mbtrain_sw_degrade),
    .sideband_rx_valid(mbtrain_req_rx || mbtrain_resp_rx),
    .sideband_tx_ready(mbtrain_req_tx_ready || mbtrain_resp_tx_ready));

  // Start that belongs to the current training is cleared in the cycle after
  // ACTIVE begins. Such a Start was set when training began, or was written
  // while a down Link was training, after a software request for a down state
  // had delayed it. A Start written on an up Link remains set for the full
  // training that the Start requests. The register block proves this.
  logic start_for_this_training;
  always_ff @(posedge clk) begin
    start_for_this_training <= !rst && swStartLinkTraining &&
      (start_for_this_training ||
          ltsm_state == LT_SBINIT && state_changed && sw_start_q ||
       sw_start_rose && !is_link_up_status(rdi_plStateSts) &&
         !(ltsm_state inside {LT_RESET, LT_ACTIVE, LT_TRAINERROR}));
  end

  assume_link_training_start_cleared_in_active: assume property (
      ltsm_state == LT_ACTIVE && state_changed && swStartLinkTraining &&
          start_for_this_training |=>
        !swStartLinkTraining
  );

  cover_link_training_start_held_in_active: cover property (
      ltsm_state == LT_ACTIVE && state_changed && swStartLinkTraining &&
          start_for_this_training
  );

  cover_link_training_start_written_late: cover property (
      ltsm_state == LT_ACTIVE && state_changed && swStartLinkTraining &&
          !start_for_this_training
  );

  // Requester engine is quiet unless started or in a test that the engine
  // began, as d2c_engines proves. The reset of the engine is the LTSM's RESET.
  for (genvar i = 0; i < 8; i += 2) begin : g_d2c_req
    d2c_quiet_props #(.ENGINE_IS_DUT(1'b0)) u_quiet (
      .clk, .rst(rst || sub_reset), .start(d2c_start[i]), .done(d2c_done[i]),
      .remote_test(1'b0), .tx_valid(d2c_tx_valid[i]),
      .rx_ready(d2c_rx_ready[i]), .using_pattern(d2c_using[i]));
  end

  // Responder is quiet unless started or in a test that the remote die began,
  // as d2c_engines proves. The LTSM starts a responder only in MBINIT and
  // MBTRAIN, and the remote die ends its last test before the sub-state ends,
  // so a responder runs only in those states and may still complete a message
  // in TRAINERROR.
  localparam logic [7:0] D2C_REQ_CODE = 8'h55, D2C_RESP_CODE = 8'hAA;

  assume_link_training_d2c_responder_quiet_when_idle: assume property (
      !(ltsm_state inside {LT_MBINIT, LT_MBTRAIN, LT_TRAINERROR}) |->
        (d2c_tx_valid & D2C_RESP_CODE) == '0 &&
            (d2c_rx_ready & D2C_RESP_CODE) == '0
  );

  // Remote die runs one test at a time, so two responders never share a
  // pattern engine. A responder holds its engine only while started, including
  // done, because the remote die ends a test with the End resp and a further
  // sideband message before the remote die leaves the sub-state. After the LTSM
  // gives up training, the start is deasserted and the remote test may continue
  // until RESET clears the engine. The Tx point test responder releases its
  // engine one cycle after its start is deasserted, because the remote die may
  // leave LINKSPEED for PHY retrain during a test. d2c_engines proves both.
  assume_link_training_one_responder_per_engine: assume property (
      !(d2c_using[1] && d2c_using[3]) && !(d2c_using[5] && d2c_using[7])
  );
  logic tx_point_responder_dropped;
  assign tx_point_responder_dropped = $past(d2c_start[1]) &&
      !$past(sub_reset) &&
                                      (training_given_up ||
                                          $past(mbtrain_state) == 4'd11);
  for (genvar i = 1; i < 8; i += 2) begin : g_d2c_rsp
    d2c_fresh_props #(.ENGINE_IS_DUT(1'b0)) u_fresh (
      .clk, .rst(rst || sub_reset), .start(d2c_start[i]),
      .tx_valid(d2c_tx_valid[i]), .rx_ready(d2c_rx_ready[i]),
      .using_pattern(d2c_using[i]));

    assume_link_training_responder_using_only_in_substate: assume property (
        d2c_using[i] |-> !sub_reset && (d2c_start[i] ||
          (i == 1 ? tx_point_responder_dropped :
                    $past(d2c_using[i] && !sub_reset) && training_given_up))
    );
  end

  // At most one client uses the pattern writer and at most one uses the pattern
  // reader, which the crossings and engines assume
  logic [4:0] writer_users, reader_users;
  assign writer_users = {d2c_using[7], d2c_using[5], d2c_using[2], d2c_using[0],
                         mbinit_pw_using};
  assign reader_users = {d2c_using[6], d2c_using[4], d2c_using[3], d2c_using[1],
                         mbinit_pr_using};

  assert_link_training_one_writer_user: assert property (
      $countones(writer_users) <= 1
  );

  assert_link_training_one_reader_user: assert property (
      $countones(reader_users) <= 1
  );

  // Each engine accepts only the messages of its test and only during that
  // test, as d2c_engines proves. Engine i runs test i/2, with requesters at
  // even i.
  logic [7:0] d2c_test_open;
  for (genvar i = 0; i < 8; i++) begin : g_d2c_claim
    d2c_claim_props #(.ENGINE_IS_DUT(1'b0), .TEST(i / 2),
                     .IS_REQUESTER(i % 2 == 0),
                         .MAY_ABANDON_TEST(i == 1)) u_claim (
      .clk, .rst(rst || sub_reset), .start(d2c_start[i]), .done(d2c_done[i]),
      .rx_valid(sbLaneIo_rx_valid), .rx_data(sbLaneIo_rx_bits_data),
      .rx_ready(d2c_rx_ready[i]));
    assign d2c_test_open[i] = u_claim.test_in_progress;
  end

  // Remote die runs one test of each kind at a time, so at most one Tx
  // responder and one Rx responder are in a test. The test ends before the
  // remote die leaves the sub-state, so a test is open only while the responder
  // is started, or until RESET after training is given up. The Tx point test
  // ends when its start is deasserted.
  assume_link_training_one_responder_open_per_kind: assume property (
      !(d2c_test_open[1] && d2c_test_open[3]) &&
          !(d2c_test_open[5] && d2c_test_open[7])
  );
  for (genvar i = 1; i < 8; i += 2) begin : g_d2c_rsp_open
    assume_link_training_responder_open_while_started: assume property (
        d2c_test_open[i] |-> d2c_start[i] ||
          (i == 1 ? tx_point_responder_dropped : $past(d2c_test_open[i]) &&
              training_given_up)
    );
  end

  // Every packet is claimed by at most one LTSM client, which is the Chisel
  // assert "Multiple modules asserting RX ready"
  assert_link_training_one_packet_claim: assert property (
      $countones(sb_claims) <= 1
  );

  // Packet is accepted exactly when the claiming client accepts it, otherwise
  // the packet would be lost or received twice. The first two claims belong to
  // the active training state machine, and the engine claims follow the claim
  // of the TRAINERROR handshake.
  assert_link_training_packet_taken_iff_claimed: assert property (
      !sideband_is_raw |-> sbLaneIo_rx_ready == |sb_claims
  );

  assert_link_training_claims_follow_owner: assert property (
      sb_claims[11:4] == d2c_rx_ready &&
      (!in_mbinit ||
        sb_claims[1:0] == {mbinit_rsp_rx_ready, mbinit_req_rx_ready}) &&
      (!in_mbtrain_state ||
        sb_claims[1:0] == {mbtrain_rsp_rx_ready, mbtrain_req_rx_ready})
  );

  // LogicalPhy offers the same packets to RDI, which accepts only Link
  // Management messages. After SBINIT the LTSM accepts only an offered packet
  // and never a Link Management message, so both never accept the same packet.
  assert_link_training_packet_not_for_rdi: assert property (
      sbLaneIo_rx_ready && !sideband_is_raw |->
        sbLaneIo_rx_valid &&
        !(sbLaneIo_rx_bits_data[21:14] inside {8'h01, 8'h02})
  );

  // Local Receiver recalibration drains a late adjust resp after ACTIVE,
  // while MBTrainSM may be claiming its own BAh messages
  cover_link_training_late_adjust_resp_claimed: cover property (
      sb_claims[15] && ltsm_state == LT_MBTRAIN
  );

  // Remote exit to PHY retrain req arrives while the local point test is
  // running, and only MBTrainSM accepts the req
  localparam logic [7:0] MBTRAIN_REQ_CODE = 8'hB5,
      LINKSPEED_RETRAIN_SUBCODE = 8'h1F;
  localparam logic [15:0] MBTRAIN_RESP_CLAIM = 16'h2;

  cover_link_training_retrain_req_claimed_mid_test: cover property (
      ltsm_state == LT_MBTRAIN && d2c_test_open[0] && sbLaneIo_rx_valid &&
      sbLaneIo_rx_bits_data[21:14] == MBTRAIN_REQ_CODE &&
      sbLaneIo_rx_bits_data[39:32] == LINKSPEED_RETRAIN_SUBCODE &&
          sb_claims == MBTRAIN_RESP_CLAIM
  );

  cover_link_training_d2c_packet_claimed: cover property (
      ltsm_state == LT_MBTRAIN && sbLaneIo_rx_valid &&
          (d2c_rx_ready & D2C_RESP_CODE) != '0
  );

  // MBInitSM and MBTrainSM continue to run after the LTSM stops them. The
  // Trainer therefore observes their calibration starts, actions and results
  // only while the matching state machine runs in its own state and no
  // TRAINERROR request is pending, and no calibration continues in TRAINERROR.
  assert_link_training_trainer_isolated_when_stopped: assert property (
      (ltsm_state != LT_MBINIT |-> !phyTrainIo_mbInitCalStart) and
      (!(ltsm_state == LT_MBTRAIN && mbtrain_start && !training_given_up) |->
         !phyTrainIo_txSelfCalStart && !phyTrainIo_rxClkCalStart &&
         !phyTrainIo_action_ready && !phyTrainIo_result_valid &&
         !phyTrainIo_remoteResult_valid)
  );

  cover_link_training_train_error_from_txselfcal: cover property (
      ltsm_state == LT_TRAINERROR && $past(ltsm_state == LT_MBTRAIN) &&
          mbtrain_state == 4'd3
  );

  cover_link_training_trainer_stopped_during_te_req: cover property (
      ltsm_state == LT_MBTRAIN && trainingTimedout && te_send_req &&
      mbtrain_state == 4'd3
  );

  // MBTrainSM and MBInitSM parts of the state code, as mbtrain and mbinit
  // prove them on their own ports, in the code that the LTSM reports for their
  // states
  logic [4:0] trainer_mbtrain_state, trainer_mbinit_state;
  assign trainer_mbtrain_state = ltsm_state != LT_MBTRAIN ? 5'h18 :
    mbtrain_state <= 4'd12 ? 5'(mbtrain_state) + 5'h08 : 5'h13;
  assign trainer_mbinit_state = mbinit_state <= 3'd5 ?
      5'(mbinit_state) + 5'h02 :
                                                5'h07;
  trainer_intf_props #(.LTSM_IS_DUT(1'b0), .PART(1)) u_trainer_mbt (
    .clk, .rst(rst || sub_reset),
    .in_part(ltsm_state == LT_MBTRAIN && !u_mbtrain.abandoned),
    .state(trainer_mbtrain_state), .action_valid(mbtrain_act_valid),
    .action_ready(mbtrain_act_ready), .action_kind(mbt_act[3]),
    .action_test(mbt_act[2]),
    .result_valid(mbtrain_res_valid), .result_ready(mbtrain_res_ready),
    .init_cal_done(1'b0), .tx_sweep_decision_accepted(1'b0),
        .tx_sweep_decision_is_finish(1'b0),
    .engine_start(|mbtrain_req_start), .engine_done(|mbtrain_req_done),
    .engine_is_sweep(mbtrain_req_start[1] || mbtrain_req_start[3]),
    .engine_results_valid(|mbtrain_req_result_valid));
  trainer_intf_props #(.LTSM_IS_DUT(1'b0), .PART(2)) u_trainer_mbi (
    .clk, .rst(rst || sub_reset), .in_part(1'b1), .state(trainer_mbinit_state),
    .action_valid(1'b0), .action_ready(1'b0), .action_kind(1'b0),
    .action_test(1'b0),
    .result_valid(1'b0), .result_ready(1'b0),
    .init_cal_done(phyTrainIo_mbInitCalDone), .tx_sweep_decision_accepted(1'b0),
    .tx_sweep_decision_is_finish(1'b0), .engine_start(1'b0), .engine_done(1'b0),
    .engine_is_sweep(1'b0), .engine_results_valid(1'b0));

  // Trainer's assumptions on the LTSM over PhyTrainIO
  trainer_intf_props #(.LTSM_IS_DUT(1'b1)) u_trainer (
    .clk, .rst, .in_part(1'b1), .state(phyTrainIo_ltsmState),
    .action_valid(phyTrainIo_action_valid),
    .action_ready(phyTrainIo_action_ready),
    .action_kind(phyTrainIo_action_bits_kind),
    .action_test(phyTrainIo_action_bits_testKind),
    .result_valid(phyTrainIo_result_valid),
    .result_ready(phyTrainIo_result_ready),
    .init_cal_done(phyTrainIo_mbInitCalDone),
    .tx_sweep_decision_accepted(phyTrainIo_eyeDecision_valid &&
                                phyTrainIo_eyeDecision_ready &&
                                phyTrainIo_eyeDecision_bits_target == 1'b0),
    .tx_sweep_decision_is_finish(phyTrainIo_eyeDecision_bits_kind),
    .engine_start(1'b0), .engine_done(1'b0), .engine_is_sweep(1'b0),
        .engine_results_valid(1'b0));

  // Requester engines return results once per test, and the Tx eye sweep
  // once per step, as d2c_engines proves
  for (genvar i = 0; i < 4; i++) begin : g_step
    d2c_step_props #(.ENGINE_IS_DUT(1'b0), .HAS_DECISION(i == 1)) u_step (
      .clk, .rst(rst || sub_reset), .start(d2c_start[2 * i]),
      .done(d2c_done[2 * i]),
          .results_valid(engine_outputs[i][RESULT_VALID_BIT]),
      .sweep_decision_accepted(i == 1 && txew_dec_valid && txew_dec_ready),
      .sweep_decision_is_finish(txew_dec_bits));
  end

  cover_link_training_writer_handoff: cover property (
      d2c_using[0] ##[1:$] !d2c_using[0] ##[1:$] d2c_using[2]
  );

  // Each reader client holds the reader from its request to its response,
  // as mbinit and d2c_engines prove
  logic [4:0] reader_client_req_valid, reader_client_req_ready,
      reader_client_resp_valid, reader_client_resp_ready;
  assign reader_client_req_valid = {pr_c4_valid, pr_c3_valid, pr_c2_valid,
      pr_c1_valid,
                                    pr_c0_valid};
  assign reader_client_req_ready = {pr_c4_req_ready, pr_c3_req_ready,
                                    pr_c2_req_ready, pr_c1_req_ready,
                                        pr_c0_req_ready};
  assign reader_client_resp_valid = {pr_c4_rsp[19], pr_c3_rsp[19],
                                     pr_c2_rsp[19], pr_c1_rsp[19],
                                     pr_c0_rsp[19]};
  assign reader_client_resp_ready = {pr_c4_resp_ready, pr_c3_resp_ready,
                                     pr_c2_resp_ready, pr_c1_resp_ready,
                                     pr_c0_resp_ready};
  logic [4:0][55:0] reader_client_req;
  for (genvar i = 0; i < 5; i++) begin : g_pr_client
    pattern_reader_client_props #(.CLIENT_IS_DUT(1'b0),
                                .MAY_ABANDON_TEST(i == 1)) u_prc (
      .clk, .rst(rst || sub_reset), .using_reader(reader_users[i]),
      .req_valid(reader_client_req_valid[i]),
          .req_ready(reader_client_req_ready[i]),
      .req_bits(reader_client_req[i]), .done(reader_client_done[i]),
      .resp_valid(reader_client_resp_valid[i]),
          .resp_ready(reader_client_resp_ready[i]));
  end

  // Each sender takes one window for each LFSR clear or MBINIT init req, no
  // later than its resp, and no other module sends such a resp, as mbinit,
  // mbtrain and d2c_engines prove. The senders are in the order of snd_valid,
  // each with its reader client, if any.
  logic [11:0][127:0] sender_data;
  logic [11:0] sender_rx_valid, sender_rx_ready, sender_reader_accepted,
      sender_reader_req_valid, sender_reader_done;
  logic [4:0] reader_client_accepted;
  logic pr_window_accepted, sideband_rx_accepted, sideband_tx_accepted;
  assign sideband_rx_accepted = sbLaneIo_rx_valid && sbLaneIo_rx_ready;
  assign sideband_tx_accepted = sbLaneIo_tx_valid && sbLaneIo_tx_ready;
  assign pr_window_accepted = patternReaderIo_req_valid &&
      patternReaderIo_req_ready;
  assign reader_client_accepted =
      reader_client_req_valid & reader_client_req_ready;
  assign sender_data = {snd_data_11, snd_data_10, snd_data_9, snd_data_8,
                        snd_data_7, snd_data_6, snd_data_5, snd_data_4,
                        snd_data_3, snd_data_2, snd_data_1, snd_data_0};
  always_comb begin
    sender_reader_accepted = '0;
    sender_rx_valid = {12{sbLaneIo_rx_valid}};
    sender_rx_valid[9] = mbinit_req_rx || mbinit_resp_rx;
    sender_rx_ready = 12'(d2c_rx_ready);
    sender_rx_ready[9] = mbinit_req_rx_ready || mbinit_rsp_rx_ready;
    {sender_reader_accepted[6], sender_reader_accepted[4],
        sender_reader_accepted[3], sender_reader_accepted[1],
        sender_reader_accepted[9]} = reader_client_accepted;
    sender_reader_req_valid = '0;
    {sender_reader_req_valid[6], sender_reader_req_valid[4],
        sender_reader_req_valid[3], sender_reader_req_valid[1],
        sender_reader_req_valid[9]} = reader_client_req_valid;
    sender_reader_done = '0;
    {sender_reader_done[6], sender_reader_done[4], sender_reader_done[3],
        sender_reader_done[1], sender_reader_done[9]} =
      reader_client_done;
  end
  for (genvar i = 0; i < 12; i++) begin : g_pr_ask
    phy_message_props #(
      .SENDER_IS_DUT(1'b0), .HAS_RAW(1'b0)
    ) u_message (
      .clk, .rst, .packet_mode(1'b1), .valid(snd_valid[i]),
      .word(sender_data[i]));
    localparam bit IS_READER_CLIENT = i inside {1, 3, 4, 6, 9};
    pattern_reader_ask_props #(
      .CLIENT_IS_DUT(1'b0), .HAS_READER(IS_READER_CLIENT),
          .MAY_ABANDON_TEST(i == 1)
    ) u_ask (
      .clk, .rst(rst || sub_reset), .rx_valid(sender_rx_valid[i]),
      .rx_ready(sender_rx_ready[i]), .rx_data(sbLaneIo_rx_bits_data),
      .tx_valid(snd_valid[i]),
      .tx_ready(snd_ready[i]), .tx_data(sender_data[i]),
      .req_valid(sender_reader_req_valid[i]),
          .req_accepted(sender_reader_accepted[i]),
          .req_done(sender_reader_done[i]),
      .let_go(i == 1 && !d2c_start[1]));
  end

  // Sideband message leaves unchanged from the block that built the message.
  // Every outgoing message comes from one block and is accepted from that block
  // in the same cycle, so no message is lost, duplicated, merged or spurious.
  localparam int SENDERS = 22;
  logic [SENDERS-1:0] message_sent;
  logic [SENDERS-1:0][127:0] message_data;
  assign message_sent = {oth_valid & oth_ready, snd_valid & snd_ready};
  assign message_data = {oth_data_9, oth_data_8, oth_data_7, oth_data_6,
                         oth_data_5, oth_data_4, oth_data_3, oth_data_2,
                         oth_data_1, oth_data_0, sender_data};

  // With the Link up no local message carries data, which would occupy the
  // sideband twice as long. The RDI response time for a PM request depends on
  // this.
  assert_link_training_no_data_packet_on_up_link: assert property (
      sbLaneIo_tx_valid && ltsm_state inside {LT_ACTIVE, LT_PHYRETRAIN} |->
        sbLaneIo_tx_bits_data[4:0] == OPCODE_MESSAGE
  );

  cover_link_training_message_sent_in_active: cover property (
      sideband_tx_accepted && ltsm_state == LT_ACTIVE
  );

  assert_link_training_one_message_sender: assert property (
      sideband_tx_accepted ? $onehot(message_sent) : message_sent == '0
  );
  for (genvar i = 0; i < SENDERS; i++) begin : g_msg
    assert_link_training_message_sent_unchanged: assert property (
        message_sent[i] |-> sbLaneIo_tx_bits_data == message_data[i]
    );

    cover_link_training_message_sent: cover property (message_sent[i]);
  end

  // Test engines and the local TRAINERROR request are served by the
  // arbiter. While one of these senders waits, every other sender is served at
  // most once, so the waiting message is sent eventually. In TRAINERROR no
  // engine sends, and RESET clears the engines.
  localparam int ARBITRATED_SENDERS = 16;
  wire [8:0] arbiter_valid = {oth_valid[4], snd_valid[7:0]};
  wire [8:0] arbiter_ready = {oth_ready[4], snd_ready[7:0]};
  for (genvar i = 0; i < 9; i++) begin : g_turn
    wire sender_waiting = arbiter_valid[i] && !arbiter_ready[i] &&
        ltsm_state != LT_TRAINERROR;
    logic [$clog2(ARBITRATED_SENDERS):0] other_grants_count;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) other_grants_count <= '0;
      else if (!sender_waiting) other_grants_count <= '0;
      else if (sideband_tx_accepted && other_grants_count != '1) begin
        other_grants_count <= other_grants_count + 1'b1;
      end
    end

    assert_link_training_sender_gets_turn: assert property (
        sender_waiting && sideband_tx_accepted |->
            other_grants_count < $bits(other_grants_count)'(ARBITRATED_SENDERS -
            1)
    );

    assert_link_training_waiting_sender_drives_tx: assert property (
        sender_waiting |-> sbLaneIo_tx_valid
    );

    cover_link_training_sender_passed_by_others: cover property (
        other_grants_count == $bits(other_grants_count)'(2) && arbiter_valid[i] &&
            arbiter_ready[i]
    );

    assert_link_training_waiting_message_sent: assert property (
        arbiter_valid[i] |->
            s_eventually (arbiter_ready[i] || !arbiter_valid[i] ||
          ltsm_state == LT_TRAINERROR || sbCtrlIo_freezeAcceptingPackets)
    );
  end

  // In TRAINERROR training is over, regardless of the step that a block was in.
  // Only the two blocks of the TRAINERROR handshake still send.
  localparam logic [SENDERS-1:0] TE_SENDERS_MASK = SENDERS'(3) << 16;

  assert_link_training_only_te_handshake_sent_in_te: assert property (
      ltsm_state == LT_TRAINERROR |-> (message_sent & ~TE_SENDERS_MASK) == '0
  );

  cover_link_training_test_message_pending_in_te: cover property (
      ltsm_state == LT_TRAINERROR && snd_valid[7:0] != '0 && sbLaneIo_tx_ready
  );

  // Test runs with the settings requested by the state machine that started
  // the test, and that state machine receives the unchanged engine result. The
  // entries are in engine order. MBINIT runs only the Tx point test.
  logic [3:0][77:0] engine_settings, mbtrain_settings;
  logic [3:0][1:0] engine_resp_type, mbtrain_resp_type;
  assign engine_settings = {eng_set_3, eng_set_2, eng_set_1, eng_set_0};
  assign mbtrain_settings = {mbt_set_3, mbt_set_2, mbt_set_1, mbt_set_0};

  // Training Setup registers of software replace the settings when software
  // requests the override. The Data Pattern in the registers is both sent and
  // compared, except that a Valid Lane test has none.
  logic [75:0] software_settings;
  assign software_settings = {linkTrainingParameters_clockPhase,
                              linkTrainingParameters_dataPattern,
                              linkTrainingParameters_validPattern,
                              linkTrainingParameters_patternMode,
                              linkTrainingParameters_iterationCount,
                              linkTrainingParameters_idleCount,
                              linkTrainingParameters_burstCount,
                              linkTrainingParameters_maxErrorThreshold,
                              linkTrainingParameters_comparisonMode};
  function automatic logic [1:0] software_pattern_type(
      logic [1:0] local_training_requested);
    if (local_training_requested == 2'd1) return 2'd1;
    return linkTrainingParameters_dataPattern == 3'd1 ? 2'd2 : 2'd3;
  endfunction
  logic [3:0][77:0] requested_settings;
  assign requested_settings = {mbtrain_settings[3:1], in_mbinit ?
      mbi_set_0 : mbtrain_settings[0]};
  assign engine_resp_type = {eng_rsp_type_3, eng_rsp_type_2, eng_rsp_type_1,
                             eng_rsp_type_0};
  assign mbtrain_resp_type = {mbt_rsp_type_3, mbt_rsp_type_2, mbt_rsp_type_1,
                              mbt_rsp_type_0};
  for (genvar i = 0; i < 4; i++) begin : g_test
    assert_link_training_test_settings_as_requested: assert property (
        d2c_start[2*i] |-> (in_mbtrain_state || i == 0 && in_mbinit) &&
          engine_settings[i] == (linkOpParamOverride
            ? {software_pattern_type(requested_settings[i][77:76]),
                software_settings} : requested_settings[i])
    );

    cover_link_training_test_settings_overridden: cover property (
        d2c_start[2*i] && linkOpParamOverride &&
            software_settings != requested_settings[i][75:0]
    );

    cover_link_training_test_pattern_not_default: cover property (
        d2c_start[2*i] && linkOpParamOverride &&
          engine_settings[i][77:76] != requested_settings[i][77:76]
    );

    assert_link_training_test_type_forwarded: assert property (
        d2c_start[2*i+1] |->
            in_mbtrain_state && engine_resp_type[i] == mbtrain_resp_type[i] ||
          i == 0 && in_mbinit && engine_resp_type[i] == mbi_rsp_type_0
    );

    assert_link_training_test_result_forwarded: assert property (
        in_mbtrain_state |-> mbtrain_inputs[i] == engine_outputs[i]
    );
  end

  // Of the responders, MBTRAIN observes only the done flag of the Tx point test
  assert_link_training_tx_point_done_forwarded: assert property (
      in_mbtrain_state |-> mbt_rsp_done == d2c_done[1]
  );

  assert_link_training_init_test_result_forwarded: assert property (
      in_mbinit |-> mbi_in_0 == eng_out_0 && mbi_rsp_done == d2c_done[1]
  );

  // Pattern and lane selection of a test are stable from its start, as the
  // engine requires. The masked engines are both Tx responders and the Rx eye
  // sweep.
  for (genvar i = 0; i < 4; i++) begin : g_rsp_held
    assert_link_training_responder_pattern_type_held: assert property (
        d2c_start[2*i+1] && $past(d2c_start[2*i+1]) |->
            $stable(engine_resp_type[i])
    );
  end
  wire [2:0] masked_engine_start = {d2c_start[6], d2c_start[3], d2c_start[1]};

  assert_link_training_rx_lane_mask_held: assert property (
      (masked_engine_start & $past(masked_engine_start)) != '0 |->
          $stable(rxLaneMask)
  );

  // MBINIT.REPAIRMB counts consecutive iterations, and no MBTRAIN test does
  assert_link_training_per_lane_detect_only_in_mbinit: assert property (
      d2c_start[1] |-> rsp0_detect == in_mbinit
  );

  assert_link_training_detect_mode_held: assert property (
      d2c_start[1] && $past(d2c_start[1]) |-> $stable(rsp0_detect)
  );

  assert_link_training_remote_result_forwarded: assert property (
      in_mbtrain_state |-> mbt_remote_res == eng_remote_res
  );

  logic [4:0][50:0] writer_client_req;
  logic [4:0] writer_client_complete, writer_client_grant, reader_client_done;
  logic [4:0][19:0] reader_client_resp;
  assign writer_client_req = {pw_c4_req, pw_c3_req, pw_c2_req, pw_c1_req,
      pw_c0_req};
  assign writer_client_complete = {pw_c4_complete, pw_c3_complete,
      pw_c2_complete,
                                   pw_c1_complete, pw_c0_complete};
  assign writer_client_grant = {pw_c4_req_ready, pw_c3_req_ready,
      pw_c2_req_ready,
                                pw_c1_req_ready, pw_c0_req_ready};
  assign reader_client_req = {pr_c4_req, pr_c3_req, pr_c2_req, pr_c1_req,
      pr_c0_req};
  assign reader_client_resp = {pr_c4_rsp, pr_c3_rsp, pr_c2_rsp, pr_c1_rsp,
      pr_c0_rsp};
  assign reader_client_done = {pr_c4_done, pr_c3_done, pr_c2_done, pr_c1_done,
                               pr_c0_done};
  for (genvar i = 0; i < 5; i++) begin : g_pat
    assert_link_training_writer_request_forwarded: assert property (
        writer_users[i] |-> patternWriterIo_req_valid == writer_client_valid[i] &&
          writer_client_grant[i] == patternWriterIo_req_ready &&
          (!writer_client_valid[i] || pw_port_req == writer_client_req[i])
    );

    assert_link_training_reader_request_forwarded: assert property (
        reader_users[i] |->
            patternReaderIo_req_valid == reader_client_req_valid[i] &&
          reader_client_req_ready[i] == patternReaderIo_req_ready &&
          patternReaderIo_done == reader_client_done[i] &&
          patternReaderIo_resp_ready == reader_client_resp_ready[i] &&
          (!reader_client_req_valid[i] || pr_port_req == reader_client_req[i])
    );

    assert_link_training_pattern_response_forwarded: assert property (
        writer_client_complete[i] == patternWriterIo_resp_complete &&
        reader_client_resp[i] == pr_port_rsp
    );
  end

  assert_link_training_no_pattern_request_without_user: assert property (
      (writer_users == '0 |-> !patternWriterIo_req_valid) and
      (reader_users == '0 |->
          !patternReaderIo_req_valid && !patternReaderIo_done &&
        !patternReaderIo_resp_ready)
  );

  // Trainer and MBTrainSM observe the same action and results. The decision
  // of the Trainer reaches only the named sweep, the edges are sent with the
  // local response to the remote sweep, and the remote edges are reported
  // unchanged.
  assert_link_training_trainer_action_matches: assert property (
      phyTrainIo_action_valid && phyTrainIo_action_ready |->
        mbtrain_act_valid && mbt_act == trn_act
  );

  assert_link_training_trainer_result_matches: assert property (
      phyTrainIo_result_valid |-> mbtrain_res_valid && trn_res == mbt_res
  );

  assert_link_training_trainer_remote_result_matches: assert property (
      phyTrainIo_remoteResult_valid |-> mbt_rem_valid && trn_rem == mbt_rem
  );

  assert_link_training_trainer_handshakes_coincide: assert property (
      (phyTrainIo_action_valid && phyTrainIo_action_ready) ==
        (mbtrain_act_valid && mbtrain_act_ready) &&
      (phyTrainIo_result_valid && phyTrainIo_result_ready) ==
        (mbtrain_res_valid && mbtrain_res_ready) &&
      (phyTrainIo_remoteResult_valid && phyTrainIo_remoteResult_ready) ==
        (mbt_rem_valid && mbt_rem_ready)
  );

  assert_link_training_trainer_offers_forwarded: assert property (
      in_mbtrain_state && mbtrain_start && !training_given_up |->
        mbtrain_act_valid == phyTrainIo_action_valid &&
        phyTrainIo_result_valid == mbtrain_res_valid &&
        phyTrainIo_remoteResult_valid == mbt_rem_valid
  );

  cover_link_training_trainer_remote_result: cover property (
      phyTrainIo_remoteResult_valid && phyTrainIo_remoteResult_ready
  );

  assert_link_training_eye_decision_routed: assert property (
      txew_dec_valid == (phyTrainIo_eyeDecision_valid &&
                         !phyTrainIo_eyeDecision_bits_target) &&
      rxew_dec_valid == (phyTrainIo_eyeDecision_valid &&
                         phyTrainIo_eyeDecision_bits_target) &&
      (!txew_dec_valid || txew_dec_bits == phyTrainIo_eyeDecision_bits_kind &&
        phyTrainIo_eyeDecision_ready == txew_dec_ready) &&
      (!rxew_dec_valid || rxew_dec_bits == phyTrainIo_eyeDecision_bits_kind &&
        phyTrainIo_eyeDecision_ready == rxew_dec_ready)
  );

  assert_link_training_eye_edges_forwarded: assert property (
      rxew_edges == trn_edges && port_remote_edges == rxew_remote_edges &&
      trn_phase == rxpt_phase
  );

  // Spacing of reader windows, independent of the client. Two consecutive
  // sideband messages separate the start of a window from the next request, on
  // which pattern_reader_cross depends. They are the local resp to the remote
  // req and then the next remote req. A request dropped before its window
  // opened is also followed by both messages before another request. RESET
  // counts as both, because SBINIT comes first. A Tx point test abandoned in
  // LINKSPEED counts as the first message, because abandoning the test requires
  // the remote response to the local exit message, which is sent after the req
  // that opened the window.
  function automatic logic is_arming_message(
      logic [127:0] packet_bits, logic resp);
    return packet_bits[21:14] == (resp ? 8'h8A : 8'h85) &&
        packet_bits[39:32] == 8'h02 ||
           packet_bits[21:14] == (resp ? 8'hAA : 8'hA5) &&
             packet_bits[39:32] inside {8'h03, 8'h09, 8'h0D, 8'h0E};
  endfunction
  logic reader_req_waiting, reader_req_raised;
  assign reader_req_raised = patternReaderIo_req_valid && !reader_req_waiting;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      reader_req_waiting <= 1'b0;
    end else begin
      reader_req_waiting <= patternReaderIo_req_valid &&
          !patternReaderIo_req_ready &&
                                 !sub_reset;
    end
  end
  logic arming_req_received, arming_resp_sent, arming_resp_pending,
      spacing_resp_sent_seen, spacing_req_received_seen,
      arming_req_for_tx_point, tx_point_arming_dropped;
  assign arming_req_received = sideband_rx_accepted &&
      is_arming_message(sbLaneIo_rx_bits_data, 1'b0);
  assign arming_resp_sent = sideband_tx_accepted &&
      is_arming_message(sbLaneIo_tx_bits_data, 1'b1);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) arming_req_for_tx_point <= 1'b0;
    else if (sub_reset || tx_point_arming_dropped) begin
      arming_req_for_tx_point <= 1'b0;
    end else if (arming_req_received) arming_req_for_tx_point <= d2c_rx_ready[1];
  end
  assign tx_point_arming_dropped = arming_req_for_tx_point && !d2c_start[1];
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      arming_resp_pending <= 1'b0;
      spacing_resp_sent_seen <= 1'b1;
      spacing_req_received_seen <= 1'b1;
    end else if (sub_reset) begin
      arming_resp_pending <= 1'b0;
      spacing_resp_sent_seen <= 1'b1;
      spacing_req_received_seen <= 1'b1;
    end else begin
      if (arming_resp_sent || tx_point_arming_dropped) begin
        arming_resp_pending <= 1'b0;
      end
      if (arming_req_received) arming_resp_pending <= 1'b1;
      if (reader_req_raised || pr_window_accepted) begin
        // Resp sent in the start cycle of a window is ordered after the
        // start, as is a message that ends a test in that cycle
        spacing_resp_sent_seen <= pr_window_accepted && arming_resp_sent ||
            tx_point_arming_dropped;
        spacing_req_received_seen <= 1'b0;
      end else begin
        if (arming_resp_sent || tx_point_arming_dropped) begin
          spacing_resp_sent_seen <= 1'b1;
        end
        if (spacing_resp_sent_seen && arming_req_received) begin
          spacing_req_received_seen <= 1'b1;
        end
      end
    end
  end

  // Remote die sends one arming req at a time and waits for the local resp,
  // in MBINIT and in each Data to Clock test
  assume_link_training_one_pending_test_req: assume property (
      sbLaneIo_rx_valid && is_arming_message(sbLaneIo_rx_bits_data, 1'b0) |->
          !arming_resp_pending
  );

  assert_link_training_reader_windows_spaced: assert property (
      reader_req_raised |->
          spacing_req_received_seen ||
          spacing_resp_sent_seen && arming_req_received
  );
  logic [4:0] last_reader_client;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) last_reader_client <= '0;
    else if (pr_window_accepted) last_reader_client <= reader_client_accepted;
  end

  cover_link_training_reader_handoff: cover property (
      pr_window_accepted && last_reader_client != '0 &&
          last_reader_client != reader_client_accepted && !$past(sub_reset)
  );

  cover_link_training_reader_handoff_from_mbinit: cover property (
      pr_window_accepted && last_reader_client[0] && !reader_client_accepted[0]
  );

  cover_link_training_reader_same_user_again: cover property (
      pr_window_accepted && last_reader_client == reader_client_accepted
  );

  // Host side of the writer crossing, as pattern_writer_cross proves it.
  // The crossing is not reset with the LTSM, and RESET ends a pending run.
  pattern_writer_host_props #(.HOST_IS_DUT(1'b0)) u_pw_host (
    .clk, .rst, .ltsm_in_reset(ltsm_state == LT_RESET),
    .req_valid(patternWriterIo_req_valid),
    .req_ready(patternWriterIo_req_ready),
    .complete(patternWriterIo_resp_complete));

  // Each writer client holds the writer from its request to the complete flag,
  // which the LTSM forwards to every client, as mbinit and d2c_engines prove
  logic [4:0] writer_client_valid, writer_client_req_ready;
  assign writer_client_valid = {pw_c4_valid, pw_c3_valid, pw_c2_valid,
      pw_c1_valid,
                                pw_c0_valid};
  assign writer_client_req_ready = {pw_c4_req_ready, pw_c3_req_ready,
                                    pw_c2_req_ready, pw_c1_req_ready,
                                        pw_c0_req_ready};
  logic [4:0][1:0] writer_client_pattern_type;
  assign writer_client_pattern_type = {pw_c4_req[50:49], pw_c3_req[50:49],
      pw_c2_req[50:49],
                                       pw_c1_req[50:49], pw_c0_req[50:49]};

  // First client is MBINIT, and the others are the engines that use the
  // writer
  logic [4:0] writer_client_done;
  assign writer_client_done = {d2c_done[7], d2c_done[5], d2c_done[2],
      d2c_done[0],
                               1'b0};
  for (genvar i = 0; i < 5; i++) begin : g_pw_client
    pattern_writer_client_props #(
      .CLIENT_IS_DUT(1'b0), .ENGINE(i != 0)
    ) u_pwc (
      .clk, .rst(rst || sub_reset), .using_writer(writer_users[i]),
      .req_valid(writer_client_valid[i]),
          .req_ready(writer_client_req_ready[i]),
      .req_type(writer_client_pattern_type[i]),
          .complete(patternWriterIo_resp_complete),
      .done(writer_client_done[i]));
  end

  // No client requests the writer in RESET, which the writer crossing requires
  assert_link_training_no_writer_request_in_reset: assert property (
      ltsm_state == LT_RESET |-> !patternWriterIo_req_valid
  );

  // Writer run lasts from the accepted request to the complete flag, or to
  // RESET. LogicalPhy runs the writer at quarter rate according to the
  // negotiated clock phase at 24 or 32 GT/s, which pattern_writer assumes
  // stable during a run.
  logic writer_at_quarter_rate;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) writer_run_open <= 1'b0;
    else if (patternWriterIo_req_valid && patternWriterIo_req_ready) begin
      writer_run_open <= 1'b1;
    end else if (patternWriterIo_resp_complete || ltsm_state == LT_RESET) begin
      writer_run_open <= 1'b0;
    end
  end
  assign writer_at_quarter_rate = negotiatedPhyParamSettings_valid &&
                                  negotiatedPhyParamSettings_bits_clockPhase &&
                                  phyCtrlIo_freqSel inside {4'd4, 4'd5};

  // All words of a run are sent on the Lanes with which the run started.
  // TRAINERROR may revert an untested reversal, as the Transmitters are
  // tri-stated there.
  assert_link_training_lane_map_held_during_writer_run: assert property (
      writer_run_open && $past(writer_run_open) &&
        $changed({localTxFunctionalLanes, negotiatedBy8, doLaneReversal}) |->
        $past(ltsm_state) == LT_TRAINERROR
  );

  // Only RESET ends a run, and a retrain does not pass through RESET, so no run
  // may be open in PHYRETRAIN before MBTRAIN is re-entered
  assert_link_training_no_writer_run_open_in_retrain: assert property (
      ltsm_state == LT_PHYRETRAIN |-> !writer_run_open
  );

  cover_link_training_writer_run_cut_by_reset: cover property (
      writer_run_open && ltsm_state == LT_RESET
  );

  assert_link_training_writer_clock_ratio_held: assert property (
      writer_run_open |-> $stable(writer_at_quarter_rate)
  );

  cover_link_training_writer_run_at_quarter_rate: cover property (
      writer_run_open && writer_at_quarter_rate
  );

  // Clock ratio changes only in SPEEDIDLE while nothing uses the clock, or
  // in RESET and TRAINERROR, where the drivers are off. The TX domain assumes
  // this.
  assert_link_training_quarter_change_while_writer_idle: assert property (
      $changed(writer_at_quarter_rate) &&
          !(ltsm_state inside {LT_RESET, LT_TRAINERROR}) &&
      ltsm_state_q != LT_RESET |->
        !writer_run_open && !patternWriterIo_req_valid &&
            !rxClkCalSendFwClkPattern &&
        ltsm_state == LT_MBTRAIN && mbtrain_state == 4'd2
  );

  cover_link_training_clock_ratio_change_in_mbtrain: cover property (
      $changed(writer_at_quarter_rate) && ltsm_state == LT_MBTRAIN
  );

  assert_link_training_cal_clock_and_track_together: assert property (
      rxClkCalSendFwClkPattern == rxClkCalSendTrkPattern
  );

  // REPAIRVAL sends a pattern with Valid in every training, so the writer has
  // sent a pattern since RESET before any later state is reached
  logic writer_run_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) writer_run_seen <= 1'b0;
    else if (ltsm_state == LT_RESET) writer_run_seen <= 1'b0;
    else if (patternWriterIo_req_valid && patternWriterIo_req_ready &&
             patternWriterIo_req_bits_patternType != 2'd0) begin
      writer_run_seen <= 1'b1;
    end
  end

  assert_link_training_pattern_sent_before_mbtrain: assert property (
      ltsm_state inside {LT_MBTRAIN, LT_LINKINIT, LT_ACTIVE, LT_PHYRETRAIN} |->
          writer_run_seen
  );

  // MBINIT.REPAIRCLK samples the remote clock as data, so the PHY samples with
  // the local clock during REPAIRCLK and switches back afterwards. The PHY
  // switches its sampling clock only on request and with arbitrary latency, and
  // RESET lasts until the PHY has switched back, which can also extend past a
  // local reset.
  wire in_repairclk = currentState == 5'h04;
  wire rx_clock_requested = phyCtrlIo_rxClkFromTxQReq;
  wire rx_clock_acknowledged = phyCtrlIo_rxClkFromTxQAck;
  wire rx_clock_returned = !rx_clock_requested && !rx_clock_acknowledged;

  assume_link_training_rx_clock_moves_only_on_request: assume property (
      $past(rx_clock_acknowledged == rx_clock_requested) &&
          $stable(rx_clock_requested) |->
        rx_clock_acknowledged == rx_clock_requested
  );

  assert_link_training_rx_clock_returned_at_reset_exit: assert property (
      reset_exit |-> !$past(rx_clock_acknowledged)
  );

  cover_link_training_rx_clock_returned_late: cover property (
      ltsm_state == LT_RESET && rx_clock_acknowledged &&
          local_training_requested && locked_at_requested_rate &&
      cycles_in_reset >= resetMin ##[1:$] !rx_clock_acknowledged
          ##[1:$] reset_exit
  );

  // Each new rate requires a request. Until the PHY has answered the request,
  // with arbitrary latency, the lock indication may refer to the previous rate.
  // The PHY is not reset with the controller, so the rate of the PHY and a
  // previous ack can persist after reset.
  wire rate_req = phyCtrlIo_freqReq;
  wire rate_ack = phyCtrlIo_freqAck;

  assume_link_training_rate_ack_follows_req: assume property (
      (!$past(rst) && !$past(rate_ack) && rate_ack |-> rate_req) and
      (!$past(rst) && $past(rate_ack) && !rate_ack |-> !rate_req)
  );
  logic lock_rate_valid;
  logic [3:0] locked_rate;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      lock_rate_valid <= 1'b0;
      locked_rate <= '0;
    end else if (rate_req && rate_ack) begin
      lock_rate_valid <= 1'b1;
      locked_rate <= phyCtrlIo_freqSel;
    end
  end
  wire locked_at_requested_rate = phyCtrlIo_pllLock && !rate_req && !rate_ack &&
                                  lock_rate_valid &&
                                      locked_rate == phyTrainIo_speedMode;

  assume_link_training_repairclk_bypass_held: assume property (
      in_repairclk && $past(in_repairclk) |-> $stable(repairClkBypass)
  );

  // Local clock is requested only in REPAIRCLK, so a timeout releases the
  // clock. A pending request nevertheless waits for its ack, which could
  // otherwise arrive unobserved.
  assert_link_training_rx_clock_requested_only_in_repairclk: assert property (
      rx_clock_requested |->
          $past(in_repairclk && !repairClkBypass ||
          rx_clock_requested && !rx_clock_acknowledged)
  );

  assert_link_training_rx_clock_req_held_until_ack: assert property (
      rx_clock_requested && !rx_clock_acknowledged |=> rx_clock_requested
  );

  // PHY receives the request with latency, so an ack still asserted from
  // the previous request could be taken for the new ack
  assert_link_training_rx_clock_req_after_ack_low: assert property (
      $rose(rx_clock_requested) |-> !$past(rx_clock_acknowledged)
  );

  assert_link_training_rx_clock_requested_in_repairclk: assert property (
      !$past(rst) && $past(in_repairclk && !repairClkBypass) && in_repairclk |->
          rx_clock_requested
  );

  // MBINIT starts its reader after the LTSM reports the clock as settled, which
  // is while the PHY samples with the requested clock. A test therefore neither
  // starts before the clock switch nor waits after the switch. The report is
  // withheld after training is given up, because MBINIT would request its
  // reader a second time.
  assert_link_training_rx_clock_settled_reported: assert property (
      mbinit_rx_clk_settled == (ltsm_state == LT_MBINIT &&
        (in_repairclk && !repairClkBypass ? rx_clock_requested &&
            rx_clock_acknowledged :
                                      !rx_clock_requested &&
                                          !rx_clock_acknowledged))
  );

  assert_link_training_reader_on_local_clock_in_repairclk: assert property (
      (pr_window_accepted ||
          reader_window_open) && in_repairclk && !repairClkBypass |->
        rx_clock_requested && rx_clock_acknowledged
  );

  assert_link_training_reader_on_remote_clock_elsewhere: assert property (
      pr_window_accepted && !in_repairclk &&
          ltsm_state inside {LT_MBINIT, LT_MBTRAIN} |->
        !rx_clock_requested && !rx_clock_acknowledged
  );

  assert_link_training_mbtrain_reader_on_remote_clock: assert property (
      reader_window_open && ltsm_state == LT_MBTRAIN |->
          !rx_clock_requested && !rx_clock_acknowledged
  );

  // Reader crossing blocks requests while the clock switches, and requires
  // that no request is pending when a switch starts. A request may be raised in
  // the cycle in which the switch completes, possibly by the clock request
  // itself.
  assert_link_training_no_reader_req_during_clock_move: assert property (
      rx_clock_requested != rx_clock_acknowledged |-> !patternReaderIo_req_valid
  );

  assert_link_training_no_pending_req_at_clock_move: assert property (
      $changed(rx_clock_requested) |->
        !$past(patternReaderIo_req_valid && !patternReaderIo_req_ready)
  );

  assert_link_training_one_clock_move_per_reader_req: assert property (
      $changed(rx_clock_requested) && patternReaderIo_req_valid |=>
          $stable(rx_clock_requested)
  );

  cover_link_training_rx_clock_move_with_reader_req: cover property (
      $rose(rx_clock_requested) && patternReaderIo_req_valid
  );

  cover_link_training_reader_in_repairclk: cover property (
      pr_window_accepted && in_repairclk && !repairClkBypass
  );

  cover_link_training_reader_after_repairclk: cover property (
      pr_window_accepted && currentState == 5'h05 && !repairClkBypass
  );

  cover_link_training_timeout_with_rx_clock_requested: cover property (
      rx_clock_requested && ltsm_state == LT_TRAINERROR
  );

  // From MBTRAIN.VALTRAINCENTER to LINKSPEED a burst uses the postamble
  // programmed by software, so no burst is open across either boundary of that
  // range. Only training that has been given up, which ends in TRAINERROR, may
  // truncate a burst.
  logic uses_programmed_postamble, is_training;
  assign uses_programmed_postamble = currentState inside {[5'h0D:5'h13]};
  assign is_training = ltsm_state inside {LT_MBINIT, LT_MBTRAIN} &&
      !training_given_up &&
                       !mbtrain_given_up;

  assert_link_training_no_burst_across_clock_mode_change: assert property (
      writer_run_open && is_training && $past(is_training) |->
          $stable(uses_programmed_postamble)
  );

  cover_link_training_burst_with_programmed_postamble: cover property (
      writer_run_open && uses_programmed_postamble
  );

  // Crossing samples the lane map and settings when the request is raised,
  // so both are stable while the request waits. done is asserted only in the
  // window opened by the response, otherwise the host would report a result for
  // a dropped request.
  assert_link_training_reader_lane_settings_held: assert property (
      reader_window_open || reader_req_waiting |->
        $stable(remoteTxFunctionalLanes) && $stable(negotiatedBy8)
  );

  assert_link_training_reader_request_held: assert property (
      reader_req_waiting && patternReaderIo_req_valid |-> $stable(pr_port_req)
  );

  assert_link_training_reader_done_only_in_window: assert property (
      patternReaderIo_done |-> reader_window_open
  );

  cover_link_training_reader_request_waits: cover property (
      reader_req_waiting && patternReaderIo_req_valid
  );

  cover_link_training_reader_request_dropped_and_repeated: cover property (
      reader_req_waiting && !patternReaderIo_req_valid
          ##[1:$] pr_window_accepted
  );

  cover_link_training_reader_window: cover property (
      reader_window_open && ltsm_state == LT_MBTRAIN ##1
        patternReaderIo_resp_valid && patternReaderIo_resp_ready
  );

  // Every reader window ends within training, so no window is open or requested
  // after the Link leaves MBTRAIN for LINKINIT. The RX domain requires this
  // because the reader shares its LFSR with the descrambler.
  assert_link_training_no_reader_window_after_mbtrain: assert property (
      ltsm_state inside {LT_LINKINIT, LT_ACTIVE} |->
        !reader_window_open && !patternReaderIo_req_valid
  );

  cover_link_training_reader_closed_after_mbtrain: cover property (
      ltsm_state == LT_LINKINIT && $past(ltsm_state == LT_MBTRAIN)
  );

  // Likewise no writer burst is in flight or requested there, so the TX domain
  // states never overlap with a pending pattern word
  assert_link_training_no_writer_burst_after_mbtrain: assert property (
      ltsm_state inside {LT_LINKINIT, LT_ACTIVE} |->
        !writer_run_open && !patternWriterIo_req_valid
  );

  // Only a transition to TRAINERROR or RESET truncates a burst. Every other
  // exit from training occurs after the last burst has ended, with enough time
  // for its postamble to be sent (mainband_tx_domain_training).
  localparam int MIN_CYCLES_BURST_TO_DONE = 4;
  logic [2:0] writer_idle_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) writer_idle_cycles <= '0;
    else if (writer_run_open || patternWriterIo_req_valid) begin
      writer_idle_cycles <= '0;
    end else if (writer_idle_cycles != '1) begin
      writer_idle_cycles <= writer_idle_cycles + 3'd1;
    end
  end

  assert_link_training_burst_ends_before_state_change: assert property (
      state_changed && ltsm_state_q inside {LT_MBINIT, LT_MBTRAIN} &&
        !(ltsm_state inside {LT_MBTRAIN, LT_TRAINERROR, LT_RESET}) |->
        writer_idle_cycles >= 3'(MIN_CYCLES_BURST_TO_DONE)
  );

  cover_link_training_burst_ended_before_linkinit: cover property (
      state_changed && ltsm_state_q == LT_MBTRAIN && ltsm_state == LT_LINKINIT
  );

  assert_link_training_no_linkinit_in_link_error: assert property (
      rdi_plStateSts == STATUS_LINKERROR [*2] |=>
        !(ltsm_state == LT_LINKINIT && ltsm_state_q != LT_LINKINIT)
  );

  // From the third clock cycle the LTSM only waits for TRAINERROR, even if RDI
  // has left LinkError by then
  logic [2:0] link_error_history;
  always_ff @(posedge clk) begin
    link_error_history <= rst ||
        ltsm_state inside {LT_RESET, LT_TRAINERROR} ? '0 :
      {link_error_history[1:0],
       link_error_history[0] || rdi_plStateSts == STATUS_LINKERROR};
  end

  assert_link_training_link_error_holds_state: assert property (
      link_error_history[2] && !(ltsm_state inside {LT_RESET, LT_TRAINERROR}) |->
        $stable(ltsm_state)
  );

  // Clock repair precedes every pattern with Valid, so clock repair never
  // follows a burst whose postamble is pending
  logic valid_pattern_burst_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) valid_pattern_burst_seen <= 1'b0;
    else if (!(ltsm_state inside {LT_MBINIT, LT_MBTRAIN})) begin
      valid_pattern_burst_seen <= 1'b0;
    end else if (patternWriterIo_req_valid && patternWriterIo_req_ready &&
             patternWriterIo_req_bits_patternType != 2'd0) begin
      valid_pattern_burst_seen <= 1'b1;
    end
  end

  assert_link_training_clock_repair_before_valid_pattern: assert property (
      patternWriterIo_req_valid && patternWriterIo_req_ready &&
        patternWriterIo_req_bits_patternType == 2'd0 |->
            !valid_pattern_burst_seen
  );

  cover_link_training_clock_repair: cover property (
      patternWriterIo_req_valid && patternWriterIo_req_ready &&
        patternWriterIo_req_bits_patternType == 2'd0
  );

  assert_link_training_d2c_start_only_in_mbinit_mbtrain: assert property (
      d2c_start != '0 |-> ltsm_state inside {LT_MBINIT, LT_MBTRAIN}
  );

  // Requesters are quiet outside MBINIT, MBTRAIN and TRAINERROR, because
  // MBInitSM and MBTrainSM leave no test open at handover
  assert_link_training_d2c_requesters_quiet_outside: assert property (
      !(ltsm_state inside {LT_MBINIT, LT_MBTRAIN, LT_TRAINERROR}) |->
        (d2c_tx_valid & D2C_REQ_CODE) == '0 &&
            (d2c_rx_ready & D2C_REQ_CODE) == '0
  );

  cover_link_training_d2c_request_in_mbtrain: cover property (
      ltsm_state == LT_MBTRAIN && (d2c_tx_valid & D2C_REQ_CODE) != '0
  );

  ///////////////////////
  // State transitions //
  ///////////////////////
  assert_link_training_reset_state_after_reset: assert property (
      first_cycle |-> ltsm_state == LT_RESET
  );

  assert_link_training_only_legal_state_arcs: assert property (
      state_changed |-> lt_arc(ltsm_state_q, ltsm_state)
  );

  // TX domain samples the state as levels, each through its own
  // synchronizer. At the lowest rate a txDivClk edge occurs every seven cycles,
  // so each level must be stable for eight cycles. ACTIVE may be shorter, and
  // training that is given up exits immediately with the drivers off. A
  // handover is still observed as LINKSPEED. LINKINIT and PHYRETRAIN each last
  // one exchange with the remote die, whose speed is unconstrained here
  // (rdi_controller
  // `assert_rdi_ctrl_retrain_active_req_after_linkinit`, and below).
  typedef enum logic [2:0] {
    GROUP_OFF, GROUP_EARLY, GROUP_LATE, GROUP_LINKINIT, GROUP_ACTIVE,
        GROUP_RETRAIN} state_group_t;
  state_group_t state_group, state_group_q;
  logic [2:0] group_cycles, group_cycles_q;
  always_comb begin
    case (ltsm_state)
      LT_MBINIT: state_group = GROUP_EARLY;
      LT_MBTRAIN: begin
        state_group = mbtrain_state >= 4'd5 && mbtrain_state != 4'd12 ?
          GROUP_LATE : GROUP_EARLY;
      end
      LT_LINKINIT: state_group = GROUP_LINKINIT;
      LT_ACTIVE: state_group = GROUP_ACTIVE;
      LT_PHYRETRAIN: state_group = GROUP_RETRAIN;
      default: state_group = GROUP_OFF;
    endcase
  end
  assign group_cycles = state_group != state_group_q ? 3'd0 : group_cycles_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      {state_group_q, group_cycles_q} <= {GROUP_OFF, 3'd0};
    end else begin
      {state_group_q, group_cycles_q} <= {state_group, group_cycles == '1 ?
          3'd7 : group_cycles + 3'd1};
    end
  end

  assert_link_training_state_levels_held_long_enough: assert property (
      state_group != state_group_q && state_group != GROUP_OFF &&
        !(state_group_q inside {GROUP_ACTIVE, GROUP_LINKINIT, GROUP_RETRAIN}) |->
            group_cycles_q == '1
  );

  cover_link_training_state_group_short: cover property (
      state_group == GROUP_LATE && state_group_q == GROUP_EARLY
  );

  cover_link_training_state_group_retrain: cover property (
      state_group == GROUP_EARLY && state_group_q == GROUP_RETRAIN
  );

  // L1/L2 is never entered, as RDI never reaches PM
  assert_link_training_never_l1_l2: assert property (ltsm_state != LT_L1_L2);

  assert_link_training_sub_fsm_reset_only_in_reset: assert property (
      sub_reset == (ltsm_state == LT_RESET)
  );

  assert_link_training_excluded_blocks_in_reset: assert property (
      left_out_reset == {10{ltsm_state == LT_RESET}}
  );

  //////////////
  // Timeouts //
  //////////////
  assert_link_training_timeout_leads_to_train_error: assert property (
      has_state_timeout(ltsm_state) && !te_send_req && residency_timer_expired |->
        ##[0:2] (te_send_req || ltsm_state == LT_TRAINERROR ||
            forceRdiLinkError)
  );

  assert_link_training_tuner_fail_ends_training: assert property (
      tuner_fail && !te_send_req |->
        ##[0:2] (te_send_req || ltsm_state == LT_TRAINERROR ||
            forceRdiLinkError)
  );

  cover_link_training_tuner_failure: cover property (
      tuner_fail && ltsm_state == LT_MBTRAIN ##[1:$] ltsm_state == LT_TRAINERROR
  );

  assert_link_training_no_early_timeout: assert property (
      $rose(trainingTimedout) |->
          $past(residency_timer_expired || te_timer_expired)
  );

  cover_link_training_stall_in_last_cycle_of_linkinit: cover property (
      ltsm_state == LT_LINKINIT && !te_send_req && rdi_stallRspReceived &&
          residency_timeout_cycles > 24'd8 &&
        state_cycles == residency_timeout_cycles - 24'd1 ##1
        (ltsm_state == LT_LINKINIT && !te_send_req &&
            $stable(residencyTimeout))[*8]
  );

  cover_link_training_short_timeout: cover property (
      $rose(trainingTimedout) && residency_timeout_cycles != '0 &&
          residency_timeout_cycles < STATE_TIMEOUT_CYCLES && !te_send_req
  );

  cover_link_training_no_timeout_programmed: cover property (
      has_state_timeout(ltsm_state) && residencyTimeout == '0 &&
          state_cycles == STATE_TIMEOUT_CYCLES ##1
        has_state_timeout(ltsm_state) && !trainingTimedout
  );

  // Software reads the time remaining of the programmed timeout, and all ones
  // without a timeout
  assert_link_training_residency_time_left_reported: assert property (
      has_state_timeout(ltsm_state) && !te_send_req && !state_changed |->
        phyTrainIo_residencyLeft == (residencyTimeout == '0 ? '1 :
          residency_timer_expired ? '0 : residencyTimeout - state_cycles)
  );

  assert_link_training_timeout_flag_held: assert property (
      $fell(trainingTimedout) |-> $past(ltsm_state) == LT_TRAINERROR
  );

  ////////////////////////
  // RESET and triggers //
  ////////////////////////
  // The programmed minimum time in RESET applies to every entry, and is 4 ms
  // after reset
  assert_link_training_min_reset_time: assert property (
      reset_exit |->
          $past(min_reset_time_met || cycles_in_reset + 25'd1 >= resetMin)
  );

  cover_link_training_long_min_reset_time: cover property (
      reset_exit && $past(resetMin) > 24'd6 && $past($stable(resetMin), 2)
  );

  cover_link_training_min_reset_time_lowered: cover property (
      reset_exit && !$past(resetMin == '0) && $past(resetMin, 4) == '1
  );

  // Power and clocks are up. RESET lasts until the pattern of the previous
  // training has stopped, and long enough for the host of the pattern to have
  // requested the stop.
  assert_link_training_reset_waits_for_pattern_stop: assert property (
      reset_exit |-> $past(!patternStopping && ltsm_state_q == LT_RESET)
  );

  cover_link_training_reset_waiting_for_pattern_stop: cover property (
      local_training_requested && patternStopping && pwrGood &&
          phyCtrlIo_pllLock &&
      cycles_in_reset >= resetMin ##1 !patternStopping ##1 reset_exit
  );

  assert_link_training_reset_exit_conditions: assert property (
      reset_exit |-> $past(pwrGood && locked_at_requested_rate)
  );

  // Active from the Adapter in the first cycle of Reset requests nothing, even
  // after an immediately preceding NOP
  cover_link_training_earlier_nop_ignored: cover property (
      rdi_plStateSts == STATUS_RESET && rdi_lpStateReq == REQ_ACTIVE &&
      $past(rdi_plStateSts != STATUS_RESET && rdi_lpStateReq == REQ_NOP) ##5
      ltsm_state == LT_RESET && rdi_lpStateReq == REQ_ACTIVE
  );

  // After RDI has entered LinkError, LinkReset or Disabled, training waits for
  // a trigger that arrives after RDI returns to Reset
  logic new_trigger_seen;
  always_ff @(posedge clk) begin
    if (rst || rdi_down) new_trigger_seen <= 1'b0;
    else if (training_trigger || swStartLinkTraining) new_trigger_seen <= 1'b1;
  end
  wire rdi_returned_to_reset = rdi_down_q && rdi_plStateSts == STATUS_RESET;

  // Start is a level that software holds until the Link is up, so Start counts
  // whenever set. Training never starts while RDI is down.
  assert_link_training_no_training_while_rdi_down: assert property (
      reset_exit |->
          $past(new_trigger_seen || training_trigger || swStartLinkTraining)
  );

  assert_link_training_reset_exit_only_with_rdi_up: assert property (
      reset_exit |-> !$past(rdi_down)
  );

  cover_link_training_training_after_rdi_down: cover property (
      rdi_returned_to_reset ##[1:$] reset_exit
  );

  // Remote pattern received while RDI is down is not retained
  cover_link_training_pattern_while_rdi_down: cover property (
      sideband_pattern_received && rdi_down
          ##1 sideband_pattern_received && rdi_down ##[1:$] rdi_returned_to_reset
          ##1
      ltsm_state == LT_RESET && !training_trigger [*8]
  );

  // Request of the previous Link may still require RDI to enter a down state.
  // No new training starts before RDI has done so.
  assert_link_training_reset_waits_for_rdi_move: assert property (
      sidebandDown && rdi_downMovePending |=> sidebandDown
  );

  cover_link_training_reset_waiting_for_rdi: cover property (
      ltsm_state == LT_RESET && local_training_requested && rdi_downMovePending &&
          pwrGood &&
      phyCtrlIo_pllLock && cycles_in_reset >= resetMin ##1 !rdi_downMovePending
          ##1
      reset_exit
  );

  // One trigger trains at most as often as the highest retry setting allows.
  // That is the first attempt and 2 ** RETRY_W - 1 retries, or 4 attempts for a
  // two-bit setting.
  assert_link_training_retry_tries_bounded: assert property (
      reset_exit_count <= 2 ** RETRY_W
  );

  cover_link_training_retry_tries_at_bound: cover property (
      reset_exit_count == 2 ** RETRY_W
  );

  assert_link_training_lowest_rate_until_mbtrain: assert property (
      (ltsm_state == LT_RESET && ltsm_state_q == LT_RESET |->
          phyTrainIo_speedMode == '0) and
      (ltsm_state inside {LT_SBINIT, LT_MBINIT} |->
        phyCtrlIo_freqSel == '0 && !rate_req)
  );

  // Rate changes only in an MBTRAIN that is still progressing, never after
  // a timeout, an error or a TRAINERROR handshake has started, and returns to 4
  // GT/s in RESET
  assert_link_training_rate_changes_only_in_mbtrain: assert property (
      $changed(phyTrainIo_speedMode) |-> $past(ltsm_state == LT_RESET) ||
        ltsm_state == LT_MBTRAIN && $past(ltsm_state == LT_MBTRAIN &&
            mbtrain_start &&
          !training_given_up)
  );

  // Every rate has a three-bit code, which is the width of pl_speedmode
  assert_link_training_rate_code_three_bits: assert property (
      phyCtrlIo_freqSel <= 4'd7 && phyTrainIo_speedMode <= 4'd7
  );

  cover_link_training_rate_change: cover property (
      $changed(phyCtrlIo_freqSel) && $past(ltsm_state == LT_MBTRAIN)
  );

  assert_link_training_drivers_off_outside_training: assert property (
      ltsm_state inside {LT_RESET, LT_SBINIT, LT_TRAINERROR} |->
        tx_data_en == '0 && !mbCtrlIo_txClkEn && !mbCtrlIo_txValidEn &&
        !mbCtrlIo_txTrackEn
  );

  // Sideband is never enabled in a TRAINERROR entered from RESET, so the
  // sideband keeps its RESET configuration. The remote SBINIT pattern is still
  // received as raw words, otherwise the pattern would be decoded as invalid
  // packets and take RDI down again. LogicalPhy answers register accesses
  // locally based on this signal.
  assert_link_training_sideband_down_reported: assert property (
      sidebandDown == sideband_is_down
  );

  // Recalibration responder relies on packet mode in ACTIVE
  assert_link_training_packet_mode_in_active: assert property (
      ltsm_state == LT_ACTIVE |-> sbCtrlIo_rxTxMode
  );

  assert_link_training_sideband_tx_idle_while_down: assert property (
      sideband_is_down |-> !sbLaneIo_tx_valid
  );

  // Every received word is drained, so no word remains pending to be taken for
  // a packet
  assert_link_training_sideband_rx_drained_while_down: assert property (
      sideband_is_down || te_from_sbinit |-> sbLaneIo_rx_ready
  );

  cover_link_training_word_in_reset_train_error: cover property (
      te_from_reset && sbLaneIo_rx_valid
  );

  cover_link_training_word_in_sbinit_train_error: cover property (
      te_from_sbinit && sbLaneIo_rx_valid
  );

  // Pattern is sent raw, as is any word still queued when SBINIT gave up. A
  // pattern word sent as a packet would consume the next message as its data,
  // so packets start only after SBINIT has completed.
  assert_link_training_packets_only_after_sbinit: assert property (
      sbCtrlIo_rxTxMode |->
          sbinit_done_seen ||
          ltsm_state_q == LT_SBINIT && ltsm_state == LT_MBINIT
  );
  phy_message_props u_message (
    .clk, .rst, .packet_mode(sbCtrlIo_rxTxMode), .valid(sideband_tx_accepted),
    .word(sbLaneIo_tx_bits_data));
  phy_pattern_end_props #(.MAX_WORDS_HELD(3)) u_pattern_end (
    .clk, .rst, .packet_mode(sbCtrlIo_rxTxMode), .taken(sideband_tx_accepted),
    .word(sbLaneIo_tx_bits_data));

  assert_link_training_sideband_rx_enabled: assert property (sbCtrlIo_rxEn);

  ////////////
  // SBINIT //
  ////////////
  assert_link_training_sbinit_runs_only_in_sbinit: assert property (
      (sbinit_start |-> ltsm_state == LT_SBINIT) and
      (ltsm_state == LT_SBINIT && !sbinit_done && !trainingTimedout |->
          sbinit_start)
  );

  assert_link_training_mbinit_after_sbinit_done: assert property (
      ltsm_state == LT_MBINIT && ltsm_state_q == LT_SBINIT |->
          $past(sbinit_done)
  );

  assert_link_training_sbinit_timeout_without_handshake: assert property (
      ltsm_state == LT_SBINIT && residency_timer_expired && !sbinit_done |->
        ##[1:2] ltsm_state == LT_TRAINERROR
  );

  ////////////////////////
  // MBINIT and MBTRAIN //
  ////////////////////////
  // The Max IO Link Speed programmed by software at the start of training,
  // which MBINIT.PARAM advertises
  logic [3:0] local_max_rate_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) local_max_rate_q <= '0;
    else if (ltsm_state == LT_RESET && localPhyParamSettings_valid) begin
      local_max_rate_q <= localPhyParamSettings_bits_maxDataRate;
    end
  end

  // PHYRETRAIN sends the local retrain encoding once, and the remote die
  // compares its own encoding with the received one. Software may write Runtime
  // Link Test Control at any time, so the local encoding is stable from
  // PHYRETRAIN entry, and the remote req is resolved against the encoding that
  // was sent, as the remote die resolves it.
  localparam logic [2:0] ENCODING_TXSELFCAL = 3'b001,
      ENCODING_SPEEDIDLE = 3'b010,
                         ENCODING_REPAIR = 3'b100;
  function automatic logic [2:0] resolve_retrain_encoding(
      logic [2:0] a, logic [2:0] b);
    if (a == ENCODING_SPEEDIDLE || b == ENCODING_SPEEDIDLE) begin
      return ENCODING_SPEEDIDLE;
    end
    if (a == ENCODING_REPAIR || b == ENCODING_REPAIR) return ENCODING_REPAIR;
    return ENCODING_TXSELFCAL;
  endfunction

  // Runtime Link Test Control requests the repair of one logical transmit Lane.
  // The request counts while Busy is set and while that Lane is in use. A
  // repair selects a width that excludes the Lane, so the Link must still have
  // its full width.
  logic software_repair_needed, software_repair_possible;
  logic [15:0] tx_lanes_in_width;
  assign tx_lanes_in_width = lanes_of_code(localTxFunctionalLanes,
      negotiatedBy8);
  assign software_repair_needed = runtimeLinkCtrlBusyBit &&
      runtimeRequestForRepair &&
                                  runtimeLaneRepairId < 7'd16 &&
                                  tx_lanes_in_width[runtimeLaneRepairId[3:0]];
  assign software_repair_possible = localTxFunctionalLanes == 3'b011;

  assert_link_training_retrain_encoding_matches_table: assert property (
      ltsm_state == LT_PHYRETRAIN && state_changed |->
        retrain_local_enc == $past(!software_repair_needed ? ENCODING_TXSELFCAL :
                                   software_repair_possible ?
                                       ENCODING_REPAIR : ENCODING_SPEEDIDLE)
  );

  cover_link_training_retrain_encoding_repair: cover property (
      ltsm_state == LT_PHYRETRAIN && state_changed &&
          retrain_local_enc == ENCODING_REPAIR
  );

  cover_link_training_retrain_encoding_speed_degrade: cover property (
      ltsm_state == LT_PHYRETRAIN && state_changed &&
          retrain_local_enc == ENCODING_SPEEDIDLE
  );

  cover_link_training_repair_request_for_unused_lane: cover property (
      ltsm_state == LT_PHYRETRAIN && state_changed &&
          $past(!software_repair_needed &&
        runtimeLinkCtrlBusyBit && runtimeRequestForRepair &&
        runtimeLaneRepairId < 7'd16 && !negotiatedBy8)
  );

  // Width given to MBTRAIN.REPAIR is the half that excludes the Lane. The
  // request applies to a retrain, so a first training ignores the request.
  assert_link_training_software_repair_width: assert property (
      ltsm_state == LT_MBTRAIN |->
      mbtrain_sw_valid == (software_repair_needed && software_repair_possible &&
          phy_in_retrain) &&
      (!mbtrain_sw_valid || mbtrain_sw_degrade == (negotiatedBy8 ?
        (runtimeLaneRepairId < 7'd4 ? 3'b101 : 3'b100) :
        (runtimeLaneRepairId < 7'd8 ? 3'b010 : 3'b001)))
  );

  cover_link_training_software_repair_width_used: cover property (
      ltsm_state == LT_MBTRAIN && mbtrain_sw_valid
  );

  cover_link_training_software_repair_waits_for_retrain: cover property (
      ltsm_state == LT_MBTRAIN && mbtrain_state == MBTRAIN_REPAIR &&
          software_repair_needed && software_repair_possible &&
      !phy_in_retrain
  );

  // Fault injected by software is on the named logical transmit Lane of the
  // module whose Apply bit is set, and applies only during a retrain. The mask
  // is indexed by pin, and lane reversal sends a logical Lane on the mirrored
  // pin.
  logic [3:0] stuck_at_pin;
  assign stuck_at_pin = !doLaneReversal ? runtimeLaneRepairId[3:0] :
    (negotiatedBy8 ? 4'd7 : 4'd15) - runtimeLaneRepairId[3:0];

  assert_link_training_stuck_at_applied_to_selected_lane: assert property (
      stuckAtLaneMask == ((injectStuckAt && runtimeRequestForRepair &&
        runtimeLinkCtrlBusyBit && phy_in_retrain &&
        runtimeLaneRepairId < (negotiatedBy8 ? 7'd8 : 7'd16)) ?
          16'd1 << stuck_at_pin : 16'd0)
  );

  cover_link_training_stuck_at_with_lane_reversal: cover property (
      ltsm_state == LT_MBTRAIN && stuckAtLaneMask != '0 && doLaneReversal
  );

  cover_link_training_stuck_at_injected: cover property (
      ltsm_state == LT_MBTRAIN && stuckAtLaneMask != '0
  );

  assert_link_training_retrain_encoding_held: assert property (
      ltsm_state == LT_PHYRETRAIN && $past(ltsm_state == LT_PHYRETRAIN) |->
        $stable(retrain_local_enc)
  );

  assert_link_training_retrain_encoding_resolved: assert property (
      $past(retrain_remote_valid && ltsm_state == LT_PHYRETRAIN) |->
        retrain_resolved ==
          resolve_retrain_encoding($past(retrain_local_enc),
              $past(retrain_remote_enc))
  );

  cover_link_training_retrain_resolution: cover property (
      $past(retrain_remote_valid && ltsm_state == LT_PHYRETRAIN) &&
      retrain_resolved != ENCODING_TXSELFCAL
  );

  // RESET loads the Target Link Width into the lane maps, and MBINIT starts
  // only after RESET. The sub-state reset holds MBInitSM in reset during RESET,
  // so mbinit treats this as its own width load.
  logic target_width_loaded_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) target_width_loaded_seen <= 1'b0;
    else if (widthReset) target_width_loaded_seen <= 1'b1;
  end

  assert_link_training_target_width_loaded_before_mbinit: assert property (
      mbinit_start |-> target_width_loaded_seen && !widthReset
  );

  // Hardware tuner trains only at 4 GT/s, encoding 0h, so MBINIT.PARAM
  // advertises no higher rate. In software mode the advertised rate is the
  // programmed rate.
  assert_link_training_advertised_rate_capped: assert property (
      ltsm_state == LT_MBINIT |->
        mbinit_local_rate == (phyTrainIo_cap4GT ? 4'h0 : local_max_rate_q)
  );

  // Remote die calibrates its clock path on the local forwarded clock, so
  // no Transmitter circuit or PI phase parameter changes in RXCLKCAL
  assert_link_training_tx_settings_held_in_rxclkcal: assert property (
      ltsm_state == LT_MBTRAIN && mbtrain_state == MBTRAIN_RXCLKCAL |->
          phyTrainIo_txHold
  );

  cover_link_training_rate_cap_applied: cover property (
      ltsm_state == LT_MBINIT && phyTrainIo_cap4GT && local_max_rate_q != '0
  );

  // The other MBINIT.PARAM fields, including the UCIe-S x8 and TARR bits, are
  // the values that software had programmed at the start of training. The
  // registers derive those bits from SPMW, Force x8 Width and TARR enable.
  logic local_settings_valid_q;

  assume_link_training_local_settings_valid: assume property (
      localPhyParamSettings_valid
  );
  logic [11:0] local_settings_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      local_settings_valid_q <= 1'b0;
      local_settings_q <= '0;
    end else if (ltsm_state == LT_RESET) begin
      local_settings_valid_q <= localPhyParamSettings_valid;
      if (localPhyParamSettings_valid) begin
        local_settings_q <= {localPhyParamSettings_bits_voltageSwing,
                             localPhyParamSettings_bits_clockMode,
                             localPhyParamSettings_bits_clockPhase,
                             localPhyParamSettings_bits_ucieSx8,
                             localPhyParamSettings_bits_sbFeatExt,
                             localPhyParamSettings_bits_txAdjRuntime,
                             localPhyParamSettings_bits_moduleId};
      end
    end
  end

  assert_link_training_settings_advertised: assert property (
      ltsm_state == LT_MBINIT |-> mbinit_loc_valid == local_settings_valid_q &&
        {mbinit_loc_bits[15:11], mbinit_loc_bits[6:0]} == local_settings_q
  );

  assert_link_training_settings_kept_until_reset: assert property (
      mbinit_loc_valid |=> mbinit_loc_valid
  );

  cover_link_training_settings_loaded: cover property (
      !mbinit_loc_valid ##1 mbinit_loc_valid
  );

  cover_link_training_settings_with_x8_and_tarr: cover property (
      ltsm_state == LT_MBINIT && mbinit_loc_bits[4] && mbinit_loc_bits[2]
  );

  assert_link_training_sub_fsm_runs_only_in_its_state: assert property (
      (mbinit_start |-> ltsm_state == LT_MBINIT) and
      (ltsm_state == LT_MBINIT && !mbinit_done && !trainingTimedout |->
          mbinit_start)
      and (mbtrain_start |-> ltsm_state == LT_MBTRAIN) and
      (ltsm_state == LT_MBTRAIN && !mbtrain_done && !trainingTimedout |->
         mbtrain_start)
  );

  assert_link_training_mbtrain_after_mbinit_done: assert property (
      ltsm_state == LT_MBTRAIN && ltsm_state_q == LT_MBINIT |->
          $past(mbinit_done)
  );

  /////////////////////////
  // LINKINIT and ACTIVE //
  /////////////////////////
  assert_link_training_linkinit_only_from_mbtrain: assert property (
      ltsm_state == LT_LINKINIT && state_changed |->
        ltsm_state_q == LT_MBTRAIN && $past(mbtrain_state) == MBTRAIN_TOLINKINIT
  );

  assert_link_training_scrambler_reset_on_linkinit_entry: assert property (
      (scramblerReset |=> ltsm_state == LT_LINKINIT && state_changed) and
      (ltsm_state == LT_LINKINIT && state_changed |-> $past(scramblerReset))
  );

  // Local error or timeout leads to TRAINERROR, so after one is detected the
  // LTSM performs no handover to the next state. The error may be a pulse, so
  // the flag is held until TRAINERROR.
  logic local_error_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) local_error_pending <= 1'b0;
    else if (ltsm_state inside {LT_TRAINERROR, LT_RESET}) begin
      local_error_pending <= 1'b0;
    end else if (local_error) local_error_pending <= 1'b1;
  end

  assert_link_training_no_progress_after_error: assert property (
      ltsm_state inside {LT_MBINIT, LT_MBTRAIN, LT_PHYRETRAIN, LT_LINKINIT} &&
        (local_error || local_error_pending || rdi_down) |=>
        ltsm_state == $past(ltsm_state) || ltsm_state == LT_TRAINERROR
  );

  cover_link_training_error_held: cover property (
      ltsm_state == LT_MBTRAIN && local_error_pending && !local_error
          ##1 ltsm_state == LT_TRAINERROR
  );

  // MBInitSM and MBTrainSM continue to run, unobserved, after the LTSM gives
  // them up. No test of theirs starts after a timeout or an error, with RDI
  // down, or during a TRAINERROR handshake, and their rate requests are blocked
  // in the same way.
  wire rdi_down_stops_training = rdi_down && ltsm_state != LT_RESET;
  assign training_given_up = local_error || local_error_pending ||
      te_send_req || te_remote ||
                             rdi_down_stops_training ||
                                 ltsm_state == LT_TRAINERROR;
  assign mbtrain_given_up = trainingTimedout || mbinit_error || tuner_fail ||
                            local_error_pending || te_send_req || te_remote ||
                            rdi_down_stops_training ||
                                ltsm_state == LT_TRAINERROR;

  // Error log ignores messages that the remote die still sends for the
  // abandoned training
  assert_link_training_given_up_reported: assert property (
      givenUp == training_given_up
  );

  // MBTRAIN visit that was given up stays given up, and the LTSM ignores the
  // further outputs of MBTrainSM in that visit
  assert_link_training_given_up_held_in_mbtrain: assert property (
      ltsm_state == LT_MBTRAIN && $past(ltsm_state == LT_MBTRAIN &&
          (training_given_up || mbtrain_given_up)) |->
        training_given_up
  );

  assert_link_training_stopped_mbtrain_is_given_up: assert property (
      ltsm_state == LT_MBTRAIN && (u_mbtrain.abandoned || mbtrain_error) |->
          training_given_up
  );

  cover_link_training_given_up_by_rdi_down: cover property (
      givenUp && ltsm_state == LT_MBTRAIN && !local_error &&
          !local_error_pending && !te_remote
  );

  assert_link_training_d2c_start_only_while_running: assert property (
      d2c_start != '0 |-> (mbinit_start || mbtrain_start) && !training_given_up
  );

  cover_link_training_d2c_start_in_mbtrain: cover property (
      ltsm_state == LT_MBTRAIN && d2c_start[0]
  );
  wire tests_enabled = (mbinit_start || mbtrain_start) && !training_given_up;
  for (genvar i = 0; i < 4; i++) begin : g_asked
    assert_link_training_d2c_requester_start: assert property (
        d2c_start[2*i] == (tests_enabled &&
            (in_mbtrain_state && mbtrain_req_start[i] ||
          i == 0 && in_mbinit && mbinit_d2c_req_start))
    );

    assert_link_training_d2c_responder_start: assert property (
        d2c_start[2*i+1] == (tests_enabled &&
            (in_mbtrain_state && mbtrain_rsp_start[i] ||
          i == 0 && in_mbinit && mbinit_d2c_rsp_start))
    );
  end

  // Width writes of an abandoned state machine are also ignored, because the
  // reader may still decode the lanes of a remote test with the previous width.
  // The restore to full width in REPAIR is performed by the LTSM on its goto.
  assert_link_training_width_write_only_while_running: assert property (
      (widthWrite_txValid || widthWrite_rxValid) && !mbtrain_goto_valid |->
        !training_given_up
  );

  cover_link_training_width_write_blocked: cover property (
      ltsm_state == LT_MBTRAIN && widthWrite_rxValid && !mbtrain_goto_valid
  );

  // Both widths in LINKINIT and ACTIVE are codes that the lane maps of the TX
  // and RX controllers accept after LogicalPhy narrows the x8 code 011b to 001b
  function automatic logic is_up_link_lane_code(logic [2:0] code);
    return negotiatedBy8 ? code inside {3'b001, 3'b011, 3'b100, 3'b101}
                         : code inside {3'b001, 3'b010, 3'b011};
  endfunction

  // MBINIT holds its Valid driver based on this level, which must not be late
  assert_link_training_pattern_sending_level_forwarded: assert property (
      mbi_pattern_sending == patternSending
  );

  assert_link_training_up_link_lane_codes_legal: assert property (
      ltsm_state inside {LT_LINKINIT, LT_ACTIVE} |->
        is_up_link_lane_code(localTxFunctionalLanes) &&
            is_up_link_lane_code(remoteTxFunctionalLanes)
  );

  // In all other states each code also fits the Link. 000b means that no
  // degraded width works and maps no Lane.
  function automatic logic code_fits_link(logic [2:0] code);
    return code == '0 || is_up_link_lane_code(code);
  endfunction

  assert_link_training_lane_codes_fit_link: assert property (
      code_fits_link(localTxFunctionalLanes) &&
          code_fits_link(remoteTxFunctionalLanes)
  );

  cover_link_training_lane_code_x4: cover property (
      ltsm_state == LT_MBTRAIN && localTxFunctionalLanes == 3'b101
  );

  cover_link_training_lane_code_upper_half: cover property (
      ltsm_state == LT_MBTRAIN && localTxFunctionalLanes == 3'b010
  );

  // Both Lane maps give the same width in LINKINIT and ACTIVE, as MBINIT and
  // MBTRAIN hand them over, which LogicalPhy checks in Active
  function automatic logic [4:0] width_of(logic [2:0] code);
    case (code)
      3'b011: return negotiatedBy8 ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction

  assert_link_training_up_link_widths_match: assert property (
      ltsm_state inside {LT_LINKINIT, LT_ACTIVE} |->
        width_of(localTxFunctionalLanes) == width_of(remoteTxFunctionalLanes)
  );

  cover_link_training_x8_link_active: cover property (
      ltsm_state == LT_ACTIVE &&
          localTxFunctionalLanes != remoteTxFunctionalLanes
  );

  // Logical lanes of each Logical Lane Map code. On UCIe-S x8, 011b is the
  // module's eight lanes.
  function automatic logic [15:0] lanes_of_code(
      logic [2:0] c, logic x8_negotiated);
    case (c)
      3'b001: return 16'h00FF;
      3'b010: return 16'hFF00;
      3'b011: return x8_negotiated ? 16'h00FF : 16'hFFFF;
      3'b100: return 16'h000F;
      3'b101: return 16'h00F0;
      default: return 16'h0000;
    endcase
  endfunction

  // Reversed Transmitter sends logical lane N-1-p on physical lane p
  function automatic logic [15:0] tx_physical_lanes(
      logic [15:0] l, logic rev, logic x8_negotiated);
    logic [15:0] physical_lanes;
    for (int i = 0; i < 16; i++) begin
      physical_lanes[i] = !rev ? l[i] : x8_negotiated ?
          (i < 8 ? l[7-i] : 1'b0) : l[15-i];
    end
    return physical_lanes;
  endfunction
  wire [15:0] tx_width_lanes = tx_physical_lanes(
    lanes_of_code(localTxFunctionalLanes, negotiatedBy8), doLaneReversal,
    negotiatedBy8);

  // Transmitter outside the width is tri-stated, except in REVERSALMB, which
  // uses every Lane
  assert_link_training_tx_lanes_off_outside_width: assert property (
      !(ltsm_state == LT_MBINIT && mbinit_state == MBINIT_REVERSALMB) |->
        (tx_data_en & ~tx_width_lanes) == '0
  );

  assert_link_training_tx_lanes_on_in_width: assert property (
      ltsm_state inside {LT_LINKINIT, LT_ACTIVE} |->
          tx_data_en == tx_width_lanes
  );

  // Receivers follow the remote width. Receivers of disabled Lanes are off,
  // and all others, including Track for the local recalibration, are on after
  // LINKSPEED. A Receiver enabled later would output data captured while off,
  // which Active would accept as data with a running clock.
  logic in_reversalmb;
  logic [15:0] rx_lanes, tx_lanes;
  assign in_reversalmb = ltsm_state == LT_MBINIT &&
      mbinit_state == MBINIT_REVERSALMB;
  assign rx_lanes = lanes_of_code(
    in_reversalmb ? 3'b011 : remoteTxFunctionalLanes, negotiatedBy8);
  assign tx_lanes = in_reversalmb ? lanes_of_code(3'b011, negotiatedBy8) :
    tx_width_lanes;
  logic pin_rx_clk_en, pin_rx_valid_en, pin_rx_track_en;
  assign {pin_rx_clk_en, pin_rx_valid_en, pin_rx_track_en} = pin_lane_ctl[2:0];

  assert_link_training_rx_lanes_off_outside_width: assert property (
      (pin_rx_data_en & ~rx_lanes) == '0
  );

  assert_link_training_rx_lanes_on_in_width: assert property (
      ltsm_state inside {LT_LINKINIT, LT_ACTIVE} |->
        pin_rx_data_en == rx_lanes && pin_rx_valid_en && pin_rx_track_en
  );

  assert_link_training_rx_clock_enabled_on_up_link: assert property (
      ltsm_state inside {LT_LINKINIT, LT_ACTIVE} |-> pin_rx_clk_en
  );

  cover_link_training_degraded_rx_link_up: cover property (
      ltsm_state == LT_ACTIVE && remoteTxFunctionalLanes != 3'b011
  );

  assert_link_training_mbinit_lane_enables_reach_pins: assert property (
      in_mbinit |-> pin_lane_ctl == mbi_lane_ctl &&
        pin_rx_data_en == (mbi_rx_data_en & rx_lanes) &&
        pin_tx_data_en == (mbi_tx_data_en & tx_lanes)
  );

  assert_link_training_mbtrain_lane_enables_reach_pins: assert property (
      in_mbtrain_state |-> pin_lane_ctl == mbt_lane_ctl &&
        pin_rx_data_en == (mbt_rx_data_en & rx_lanes) &&
        pin_tx_data_en == (mbt_tx_data_en & tx_lanes)
  );

  cover_link_training_degraded_tx_link_up: cover property (
      ltsm_state == LT_ACTIVE && localTxFunctionalLanes != 3'b011
  );

  cover_link_training_reversed_tx_link_up: cover property (
      ltsm_state == LT_ACTIVE && doLaneReversal &&
          localTxFunctionalLanes != 3'b011
  );

  logic [2:0] target_width_q;
  always_ff @(posedge clk) begin
    if (rst) target_width_q <= 3'b011;
    else if (ltsm_state == LT_RESET) target_width_q <= initWidthCode;
  end

  assert_link_training_target_width_taken_at_start: assert property (
      mbinit_width_code == target_width_q
  );

  assert_link_training_target_width_reported: assert property (
      linkInitWidthCode == target_width_q
  );

  assert_link_training_x8_resolution_held: assert property (
      !$past(rst) && $past(ltsm_state) != LT_RESET |-> !$fell(negotiatedBy8)
  );

  cover_link_training_target_width_write_deferred: cover property (
      ltsm_state == LT_MBINIT && mbinit_width_code == 3'b001 &&
      initWidthCode == 3'b011
  );

  //////////////////////////////
  // LTSM reports and outputs //
  //////////////////////////////
  // The state in the Error Log codes of the spec. A handover between two states
  // has no code, so the code of one of the two states is reported.
  function automatic logic state_code_ok(logic [4:0] c);
    case (ltsm_state)
      LT_RESET: return c == 5'h00;
      LT_SBINIT: return c == 5'h01;
      LT_MBINIT: begin
        return mbinit_state < 6 ? c == 5'h02 + 5'(mbinit_state)
                                           : c inside {5'h07, 5'h08};
      end
      LT_MBTRAIN: begin
        return mbtrain_state < MBTRAIN_TOPHYRETRAIN ?
            c == 5'h08 + 5'(mbtrain_state) :
          mbtrain_state == MBTRAIN_TOPHYRETRAIN ? c inside {5'h13, 5'h15} :
                                             c inside {5'h13, 5'h16};
      end
      LT_PHYRETRAIN: return c == 5'h15;
      LT_LINKINIT: return c == 5'h16;
      LT_ACTIVE: return c == 5'h17;
      LT_TRAINERROR: return c == 5'h18;
      default: return c == 5'h19;
    endcase
  endfunction

  assert_link_training_error_log_state_code: assert property (
      state_code_ok(currentState) && phyTrainIo_ltsmState == currentState
  );

  // Exit of MBTRAIN keeps the LINKSPEED code, so the TX domain observes no
  // other state in between
  assert_link_training_handover_code_is_linkspeed: assert property (
      ltsm_state == LT_MBTRAIN &&
          mbtrain_state inside {MBTRAIN_TOPHYRETRAIN, MBTRAIN_TOLINKINIT}
        |-> currentState == 5'h13
  );
  logic negotiated_seen;
  logic [15:0] negotiated_settings_q;
  logic [3:0] negotiated_rate;
  always_ff @(posedge clk) begin
    if (rst) negotiated_seen <= 1'b0;
    else if (mbinit_negotiated) begin
      negotiated_seen <= 1'b1;
      negotiated_settings_q <= mbinit_negotiated_bits;
      negotiated_rate <= mbinit_negotiated_rate;
    end
  end

  assert_link_training_negotiated_settings_reported: assert property (
      negotiated_seen |->
          negotiated_settings_q == {negotiatedPhyParamSettings_bits_voltageSwing,
        negotiatedPhyParamSettings_bits_maxDataRate,
        negotiatedPhyParamSettings_bits_clockMode,
        negotiatedPhyParamSettings_bits_clockPhase,
        negotiatedPhyParamSettings_bits_ucieSx8,
        negotiatedPhyParamSettings_bits_sbFeatExt,
        negotiatedPhyParamSettings_bits_txAdjRuntime,
        negotiatedPhyParamSettings_bits_moduleId}
  );

  assert_link_training_negotiated_valid_after_param: assert property (
      (negotiatedPhyParamSettings_valid |->
          negotiated_seen && ltsm_state != LT_SBINIT) and
      (mbinit_negotiated && ltsm_state != LT_RESET |=>
        negotiatedPhyParamSettings_valid)
  );

  assert_link_training_training_at_negotiated_rate: assert property (
      negotiated_seen |-> mbtrain_rate == negotiated_rate
  );

  assert_link_training_requested_rate_reported: assert property (
      ($changed(phyTrainIo_speedMode) && $past(ltsm_state) != LT_RESET |->
        $past(mbtrain_freq_valid) &&
        phyTrainIo_speedMode == $past(mbtrain_freq)) and
      (ltsm_state == LT_MBTRAIN && mbtrain_start && mbtrain_freq_valid &&
          !training_given_up |=>
        phyTrainIo_speedMode == $past(mbtrain_freq))
  );

  // The LTSM requests the rate from the PHY, one change at a time, and holds
  // the request and its rate until the PHY answers. The first request after
  // reset involves no rate change.
  assert_link_training_rate_requested_from_phy: assert property (
      phyTrainIo_speedMode != phyCtrlIo_freqSel |->
        rate_req || $past(rate_req || rate_ack)
  );

  assert_link_training_rate_req_only_on_change: assert property (
      $changed(phyCtrlIo_freqSel) || $rose(rate_req) |->
        ($changed(phyCtrlIo_freqSel) || !lock_rate_valid) && $rose(rate_req) &&
        !$past(rate_ack)
  );

  assert_link_training_rate_req_held_until_ack: assert property (
      rate_req |=> rate_req != $past(rate_ack)
  );

  assert_link_training_lock_only_for_new_rate: assert property (
      mbtrain_pll_lock == locked_at_requested_rate
  );

  cover_link_training_lock_of_previous_rate: cover property (
      (ltsm_state == LT_MBTRAIN && rate_req && !rate_ack &&
          phyCtrlIo_pllLock) [*3] ##1
      rate_ack ##[1:$] !phyCtrlIo_pllLock ##[1:$] ltsm_state == LT_MBTRAIN &&
      mbtrain_pll_lock
  );

  cover_link_training_reset_during_rate_change: cover property (
      $past(rst) && rate_ack ##[1:$] !rate_ack ##1 rate_req &&
      phyCtrlIo_freqSel == '0 ##[1:$] reset_exit
  );

  // PHY that cannot lock still answers, and the rate returns to 4 GT/s
  cover_link_training_rate_without_lock: cover property (
      ltsm_state == LT_MBTRAIN && rate_req && rate_ack ##1
      !phyCtrlIo_pllLock [*1:$] ##1 ltsm_state == LT_RESET && rate_req &&
      phyCtrlIo_freqSel == '0
  );
  wire width_write_enabled = !training_given_up;

  assert_link_training_mbinit_width_written: assert property (
      ltsm_state == LT_MBINIT && mbinit_start && mbinit_width_valid &&
          width_write_enabled |->
        widthWrite_txValid && widthWrite_rxValid &&
        widthWrite_txCode == mbinit_apply_tx &&
        widthWrite_rxCode == mbinit_apply_rx
  );

  assert_link_training_mbtrain_width_written: assert property (
      ltsm_state == LT_MBTRAIN && mbtrain_start && width_write_enabled &&
          !mbtrain_goto_valid |->
        widthWrite_txValid == mbtrain_tx_width &&
        widthWrite_rxValid == mbtrain_rx_width &&
        (!mbtrain_tx_width || widthWrite_txCode == mbtrain_new_local) &&
        (!mbtrain_rx_width || widthWrite_rxCode == mbtrain_new_remote)
  );
  wire [15:0] target_lanes =
    lanes_of_code(target_width_q, 1'b0) & (negotiatedBy8 ? 16'h00ff : 16'hffff);

  assert_link_training_repair_starts_from_target_width: assert property (
      mbtrain_goto_valid && mbtrain_goto == 2'd2 |->
        widthWrite_txValid && widthWrite_rxValid &&
        lanes_of_code(widthWrite_txCode, negotiatedBy8) == target_lanes &&
        lanes_of_code(widthWrite_rxCode, negotiatedBy8) == target_lanes
  );

  cover_link_training_width_restored: cover property (
      mbtrain_goto_valid && mbtrain_goto == 2'd2 && negotiatedBy8
  );

  // "UCIe autonomously changed the Link width [...] to correct Link reliability
  // related issues". The hardware repairs errors that LINKSPEED found. A REPAIR
  // directly after PHYRETRAIN results from the retrain encoding, which requests
  // a repair only while the Busy bit is set, so software on one of the dies
  // requested the repair. If the remote die requested it, the local Receiver
  // disables its Lanes first, and LINKSPEED finds those Lanes disabled at the
  // local Transmitter. Disabling them there as well leaves the Lanes common to
  // both directions unchanged.
  wire [15:0] link_lanes = lanes_of_code(localTxFunctionalLanes,
      negotiatedBy8) &
                           lanes_of_code(remoteTxFunctionalLanes,
                               negotiatedBy8);
  logic linkspeed_seen;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state inside {LT_RESET, LT_PHYRETRAIN}) begin
      linkspeed_seen <= 1'b0;
    end else if (ltsm_state == LT_MBTRAIN && mbtrain_state == MBTRAIN_LINKSPEED) begin
      linkspeed_seen <= 1'b1;
    end
  end
  wire width_written = (widthWrite_txValid || widthWrite_rxValid) &&
                       ltsm_state != LT_RESET;

  // Lane map is applied in MBINIT.REPAIRMB and MBTRAIN.REPAIR, one
  // direction after the other. The map therefore becomes the Link's map only
  // after that state completes, and never if training is given up.
  wire lanes_changing = ltsm_state == LT_MBINIT &&
      mbinit_state == MBINIT_REPAIRMB ||
                        ltsm_state == LT_MBTRAIN &&
                            mbtrain_state == MBTRAIN_REPAIR;

  assert_link_training_widths_full_after_start: assert property (
      widthSettled == (ltsm_state == LT_SBINIT ||
        !lanes_changing && !training_given_up && ltsm_state != LT_RESET)
  );

  assert_link_training_mbinit_substate_code: assert property (
      ltsm_state == LT_MBINIT && mbinit_state <= MBINIT_REPAIRMB |->
        currentState == 5'h02 + mbinit_state
  );

  assert_link_training_mbinit_code_advances: assert property (
      !$past(rst) && ltsm_state == LT_MBINIT |->
        $past(ltsm_state) == LT_SBINIT && currentState == 5'h02 ||
        $past(ltsm_state) == LT_MBINIT && currentState >= $past(currentState)
  );
  wire training_starting = ltsm_state == LT_SBINIT ||
                           ltsm_state == LT_MBINIT &&
                               mbinit_state < MBINIT_REPAIRMB;

  assert_link_training_full_width_at_training_start: assert property (
      training_starting |-> localTxFunctionalLanes == 3'b011 &&
                 remoteTxFunctionalLanes == 3'b011 && !widthIsAsked
  );

  assert_link_training_settled_lane_codes_stable: assert property (
      widthSettled && $past(widthSettled) |->
        $stable(localTxFunctionalLanes) && $stable(remoteTxFunctionalLanes)
  );

  assert_link_training_settled_lane_codes_legal: assert property (
      widthSettled |->
        is_up_link_lane_code(localTxFunctionalLanes) &&
            is_up_link_lane_code(remoteTxFunctionalLanes)
  );

  // First remote retrain start req of a retrain, which can arrive in ACTIVE
  localparam logic [7:0] RETRAIN_START_REQ_CODE = 8'hC5,
      RETRAIN_START_REQ_SUBCODE = 8'h01;
  wire retrain_start_req_received = sbLaneIo_rx_valid &&
                                    sbLaneIo_rx_bits_data[4:0] ==
                                        OPCODE_MESSAGE &&
                                    sbLaneIo_rx_bits_data[21:14] ==
                                        RETRAIN_START_REQ_CODE &&
                                    sbLaneIo_rx_bits_data[39:32] ==
                                        RETRAIN_START_REQ_SUBCODE;
  wire accepts_retrain_req = ltsm_state inside {LT_ACTIVE, LT_PHYRETRAIN};
  logic retrain_req_seen;
  always_ff @(posedge clk) begin
    if (rst || !accepts_retrain_req) retrain_req_seen <= 1'b0;
    else if (retrain_start_req_received) retrain_req_seen <= 1'b1;
  end

  // Source of the most recently written Lanes, software or hardware. A
  // retrain enters REPAIR only on a request, and REPAIR starts from all Lanes
  // of the target. After that, the source of each direction depends on which
  // die names its Lanes. The local Lanes come from software if REPAIR takes the
  // software target. The remote Lanes come from software if the remote retrain
  // start req requests REPAIR, because a die sends that encoding only for its
  // own software. If the remote die then names every Lane, the local Receiver
  // has the Lanes named by the local die. The two directions are written in
  // either order. Lanes removed by errors in between remain attributed to the
  // hardware.
  logic remote_software_requests_repair;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state == LT_RESET ||
        ltsm_state == LT_MBTRAIN && mbtrain_state == MBTRAIN_LINKSPEED) begin
      remote_software_requests_repair <= 1'b0;
    end else if (retrain_start_req_received && accepts_retrain_req &&
        !retrain_req_seen) begin
      remote_software_requests_repair <= sbLaneIo_rx_bits_data[42:40] ==
          ENCODING_REPAIR;
    end
  end
  logic software_choice_q, width_written_seen, choice_restarts,
      lanes_named_by_software;
  logic [15:0] lanes_q;
  wire software_choice = !width_written_seen ? software_choice_q :
    choice_restarts || software_choice_q && (link_lanes == lanes_q ||
        lanes_named_by_software);
  always_ff @(posedge clk) begin
    if (rst || ltsm_state == LT_RESET) begin
      {software_choice_q, width_written_seen} <= '0;
    end else begin
      software_choice_q <= software_choice;
      width_written_seen <= width_written;
      choice_restarts <= ltsm_state == LT_PHYRETRAIN;
      lanes_named_by_software <= (!widthWrite_txValid || mbtrain_lanes_asked) &&
                                 (!widthWrite_rxValid || (mbtrain_rx_follows ?
                        mbtrain_lanes_asked : remote_software_requests_repair));
      lanes_q <= link_lanes;
    end
  end

  assert_link_training_width_source_reported: assert property (
      widthSettled |-> widthIsAsked == software_choice
  );

  assert_link_training_width_source_held: assert property (
      !widthSettled && !$past(rst) |-> $stable(widthIsAsked)
  );

  cover_link_training_no_degrade_after_software_width: cover property (
      widthIsAsked && ltsm_state == LT_MBTRAIN && widthWrite_rxValid &&
      widthWrite_rxCode == 3'b000
          ##[1:$] widthIsAsked && ltsm_state == LT_TRAINERROR
  );

  cover_link_training_software_width_in_active: cover property (
      ltsm_state == LT_ACTIVE && widthIsAsked
  );

  cover_link_training_remote_fault_after_software_width: cover property (
      ltsm_state == LT_MBTRAIN && !linkspeed_seen &&
          !remote_software_requests_repair && width_written &&
        widthWrite_rxValid && widthIsAsked ##1 link_lanes != $past(link_lanes) &&
        !widthIsAsked
  );

  cover_link_training_local_fault_after_software_width: cover property (
      ltsm_state == LT_MBTRAIN && !linkspeed_seen &&
          remote_software_requests_repair && width_written &&
        widthWrite_txValid && !mbtrain_lanes_asked && widthIsAsked ##1
        link_lanes != $past(link_lanes) && !widthIsAsked
  );

  cover_link_training_rx_width_written_first: cover property (
      ltsm_state == LT_MBTRAIN && !linkspeed_seen && width_written &&
        !widthWrite_txValid && mbtrain_rx_follows && !mbtrain_lanes_asked &&
        remote_software_requests_repair && widthIsAsked ##1 !widthIsAsked
  );

  cover_link_training_rx_first_with_software_width: cover property (
      ltsm_state == LT_MBTRAIN && !linkspeed_seen && width_written &&
        !widthWrite_txValid && mbtrain_rx_follows && mbtrain_lanes_asked &&
        !remote_software_requests_repair && widthIsAsked
            ##1 link_lanes != $past(link_lanes) &&
        widthIsAsked
  );

  cover_link_training_width_source_follows: cover property (
      ltsm_state == LT_MBTRAIN && linkspeed_seen && widthIsAsked &&
      $past(width_written) && $changed(localTxFunctionalLanes)
  );

  cover_link_training_hardware_width_after_software: cover property (
      ltsm_state == LT_MBTRAIN && $fell(widthIsAsked)
  );

  assert_link_training_rx_result_lane_mask: assert property (
      rxLaneMask == lanes_of_code(remoteTxFunctionalLanes, negotiatedBy8) &&
      rsp0_lane_mask == rxLaneMask && rsp1_lane_mask == rxLaneMask &&
      req3_lane_mask == rxLaneMask &&
      lanes_of_code(patternReaderIo_remoteFuncLanes, 1'b0) == rx_lanes
  );

  // Link on fewer Lanes than requested. LogicalPhy reports the degraded width
  // from the codes (`assert_logical_phy_width_degraded_below_requested`), also
  // in TRAINERROR.
  wire width_degraded =
    $countones(link_lanes) < $countones(target_lanes);

  cover_link_training_link_width_degraded: cover property (
      ltsm_state == LT_ACTIVE && width_degraded
  );

  cover_link_training_x8_link_width_degraded: cover property (
      ltsm_state == LT_ACTIVE && width_degraded && negotiatedBy8
  );

  cover_link_training_x8_link_full_width: cover property (
      ltsm_state == LT_ACTIVE && !width_degraded && negotiatedBy8 &&
          target_width_q == 3'b001
  );

  cover_link_training_one_direction_degraded: cover property (
      ltsm_state == LT_MBTRAIN && is_up_link_lane_code(localTxFunctionalLanes) &&
      is_up_link_lane_code(remoteTxFunctionalLanes) &&
      width_of(remoteTxFunctionalLanes) < width_of(localTxFunctionalLanes)
  );

  cover_link_training_no_degrade_possible: cover property (
      ltsm_state == LT_MBTRAIN && localTxFunctionalLanes == '0
  );

  // Sideband sends and receives packets, and uses raw patterns only in
  // RESET and SBINIT. The sideband accepts no new packet in RESET, and stops
  // accepting packets only in RESET or on the transition from TRAINERROR. A
  // TRAINERROR entered from RESET or SBINIT keeps the configuration of that
  // state. The sideband is reset only on entry to RESET.
  assert_link_training_sideband_channel_control: assert property (
      (sbCtrlIo_rxTxMode == !sideband_is_raw) and
      (sideband_is_down |-> sbCtrlIo_freezeAcceptingPackets) and
      (sbCtrlIo_freezeAcceptingPackets |->
        ltsm_state inside {LT_RESET, LT_TRAINERROR}) and
      (sbCtrlIo_sbReset |-> ltsm_state == LT_RESET && state_changed)
  );

  // Raw patterns start only with the sideband reset, so no traffic of a
  // previous Link remains in the channel when the next Link trains
  assert_link_training_raw_mode_begins_at_sideband_reset: assert property (
      $fell(sbCtrlIo_rxTxMode) |-> sbCtrlIo_sbReset
  );

  assert_link_training_raw_mode_after_packets_drained: assert property (
      $fell(sbCtrlIo_rxTxMode) |->
        sbCtrlIo_freezeAcceptingPackets && $past(sbCtrlIo_allPacketsSent)
  );

  assert_link_training_sideband_reset_one_cycle: assert property (
      sbCtrlIo_sbReset |=> !sbCtrlIo_sbReset
  );

  assert_link_training_training_pause_reported: assert property (
      trainingPaused == (mbinit_paused || mbtrain_paused) &&
      resumeTrainingDone == (resumeTrainingPending && trainingPaused)
  );

  assert_link_training_no_pause_in_reset: assert property (
      ltsm_state == LT_RESET |-> !trainingPaused
  );

  assert_link_training_remote_clock_phase_reported: assert property (
      (mbinit_negotiated |=>
        remoteAdvertisedClockPhase == $past(mbinit_adv_phase)) and
      ($changed(remoteAdvertisedClockPhase) |-> $past(mbinit_negotiated))
  );

  assert_link_training_rx_hold_follows_engines: assert property (
      phyTrainIo_rxHold == |eng_rx_hold
  );

  // Lane order flips on each REVERSALMB request, and the order that passes,
  // with which REPAIRMB starts, is kept for the rest of operation. A failed
  // training restores the kept order.
  logic kept_lane_order, reversal_req_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      kept_lane_order <= 1'b0;
      reversal_req_q <= 1'b0;
    end else begin
      reversal_req_q <= mbinit_reversal;
      if (ltsm_state == LT_MBINIT && mbinit_state == MBINIT_REPAIRMB) begin
        kept_lane_order <= doLaneReversal;
      end
    end
  end
  wire reversal_req_rose = mbinit_reversal && !reversal_req_q;

  assert_link_training_lane_order_flips_on_request: assert property (
      reversal_req_rose && ltsm_state != LT_TRAINERROR |=>
          doLaneReversal != $past(doLaneReversal)
  );

  assert_link_training_lane_order_stable: assert property (
      !reversal_req_rose && ltsm_state != LT_TRAINERROR |=>
          $stable(doLaneReversal)
  );

  assert_link_training_lane_order_restored_after_failure: assert property (
      ltsm_state == LT_TRAINERROR |=> doLaneReversal == $past(kept_lane_order)
  );

  cover_link_training_lane_order_restored: cover property (
      ltsm_state == LT_TRAINERROR && doLaneReversal != kept_lane_order
  );

  cover_link_training_lane_order_reused_in_sbinit: cover property (
      ltsm_state == LT_SBINIT && doLaneReversal
  );

  // Every engine is offered every message, and accepts only its own message
  // types. The MBINIT and MBTRAIN halves are offered messages in their own
  // state, above.
  wire [11:0][127:0] received_data = {
    rcv_data_11, rcv_data_10, rcv_data_9, rcv_data_8, rcv_data_7, rcv_data_6,
    rcv_data_5, rcv_data_4, rcv_data_3, rcv_data_2, rcv_data_1, rcv_data_0};

  assert_link_training_packet_offered_to_engines: assert property (
      rcv_valid[7:0] == {8{sbLaneIo_rx_valid}}
  );
  for (genvar i = 0; i < 12; i++) begin : g_rcv
    assert_link_training_offered_packet_unchanged: assert property (
        rcv_valid[i] |-> sbLaneIo_rx_valid &&
          received_data[i] == sbLaneIo_rx_bits_data
    );
  end

  assert_link_training_passthrough_signals_match: assert property (
      pass_out_port == pass_out_src && pass_in_dst == pass_in_port
  );

  // LINKSPEED completes a Runtime Link Test only while its training is still in
  // progress. MBTrainSM continues to run unobserved afterwards, and a Start
  // written by then applies to the next retrain.
  assert_link_training_link_test_cleared_only_in_training: assert property (
      clearRuntimeLinkCtrlBusyBit ==
        (mbt_link_test_tried && ltsm_state == LT_MBTRAIN && !training_given_up)
  );

  cover_link_training_link_test_cleared: cover property (
      clearRuntimeLinkCtrlBusyBit
  );

  cover_link_training_link_test_done_after_give_up: cover property (
      ltsm_state == LT_MBTRAIN && training_given_up && mbt_link_test_tried
  );

  // No training output remains enabled in ACTIVE, as the TX domain assumes
  assert_link_training_training_outputs_off_in_active: assert property (
      ltsm_state == LT_ACTIVE |->
        !rxClkCalSendFwClkPattern && !rxClkCalSendTrkPattern
  );

  // Clock and Track for the remote RXCLKCAL are sent only in MBTRAIN.
  // MBTrainSM is reset only in RESET, so a request interrupted by TRAINERROR
  // can remain asserted there and in the first cycle of RESET, where the
  // drivers are off.
  logic rx_clk_cal_req;
  assign rx_clk_cal_req = rxClkCalSendFwClkPattern || rxClkCalSendTrkPattern;

  assert_link_training_rx_cal_clock_only_in_mbtrain: assert property (
      rx_clk_cal_req |->
        ltsm_state == LT_MBTRAIN || !mbCtrlIo_txClkEn && !mbCtrlIo_txTrackEn
  );

  // No request in the first cycle after reset either, as the TX domain assumes
  assert_link_training_no_rx_cal_clock_after_reset: assert property (
      $past(rst) |-> !rx_clk_cal_req
  );

  // No request in LINKINIT, as the TX domain assumes
  assert_link_training_no_rx_cal_clock_in_linkinit: assert property (
      rx_clk_cal_req |-> ltsm_state != LT_LINKINIT
  );

  // States that run a continuous clock in free-running mode are entered
  // only through the remote RXCLKCAL start req, follow each other without
  // intervening cycles, and keep the negotiated clock mode throughout. The PHY
  // clock derived from these states therefore never stops before ACTIVE.
  // Training that has been given up may still advance before TRAINERROR.
  logic rx_cal_req_seen, rx_cal_req_seen_q, free_clock_state;
  assign rx_cal_req_seen = currentState == 5'h0C &&
                           (rx_cal_req_seen_q || rxClkCalSendFwClkPattern);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rx_cal_req_seen_q <= 1'b0;
    else rx_cal_req_seen_q <= rx_cal_req_seen;
  end
  assign free_clock_state = rx_cal_req_seen ||
                            currentState inside {[5'h0D:5'h13], 5'h16, 5'h17};

  assert_link_training_free_clock_states_contiguous: assert property (
      !$past(rst) && free_clock_state && !$past(free_clock_state) |->
        rx_cal_req_seen && rxClkCalSendFwClkPattern ||
          ltsm_state == LT_MBTRAIN && (training_given_up || mbtrain_given_up)
  );

  assert_link_training_reset_not_from_free_clock_state: assert property (
      !$past(rst) && ltsm_state == LT_RESET |->
        !free_clock_state && !$past(free_clock_state) && !recalInProgress
  );
  logic training_given_up_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      training_given_up_q <= 1'b0;
    end else begin
      training_given_up_q <= ltsm_state inside {LT_MBINIT, LT_MBTRAIN} &&
                                  (training_given_up_q || training_given_up ||
                                      mbtrain_given_up);
    end
  end

  assert_link_training_given_up_leads_to_train_error: assert property (
      training_given_up_q && state_changed |-> ltsm_state == LT_TRAINERROR
  );

  cover_link_training_given_up_in_mbtrain_ends: cover property (
      training_given_up_q && state_changed && ltsm_state_q == LT_MBTRAIN
  );

  assert_link_training_clock_mode_held_while_free: assert property (
      !$past(rst) && free_clock_state && $past(free_clock_state) |->
        $stable(negotiatedPhyParamSettings_valid) &&
        $stable(negotiatedPhyParamSettings_bits_clockMode)
  );

  // Recalibration also runs the clock in free-running mode, and the rate is
  // stable throughout
  assert_link_training_clock_ratio_held_in_recal: assert property (
      !$past(rst) && recalInProgress |-> $stable(writer_at_quarter_rate)
  );

  // Clock ratio is stable in those states and in the preceding cycle, so
  // the ratio never changes under a free-running clock
  assert_link_training_clock_ratio_stable_while_free: assert property (
      !$past(rst) && $changed(writer_at_quarter_rate) |->
          !free_clock_state && !$past(free_clock_state)
  );

  cover_link_training_free_clock_into_active: cover property (
      free_clock_state && currentState == 5'h17
  );

  // Pulses are spaced as the crossing into txDivClk requires
  ltsm_to_scrambler_reset_props #(.LTSM_IS_DUT(1'b1)) u_to_scr_reset (
    .clk, .rst, .pulse(scramblerReset));

  assert_link_training_lanes_low_in_linkinit: assert property (
      ltsm_state == LT_LINKINIT |->
        mbCtrlIo_txClkEn && mbCtrlIo_txValidEn && mbCtrlIo_txTrackEn &&
        !mbCtrlIo_txTrackPattern
  );

  assert_link_training_rdi_bringup_only_in_linkinit: assert property (
      rdi_doRdiBringup == (ltsm_state == LT_LINKINIT)
  );

  assert_link_training_active_only_from_linkinit: assert property (
      ltsm_state == LT_ACTIVE && state_changed |->
        ltsm_state_q == LT_LINKINIT && $past(rdi_plStateSts) == STATUS_ACTIVE
  );

  // While RDI is Active, the LTSM leaves ACTIVE only for LinkError and reports
  // LinkError no later than this transition, because the chip has to be
  // informed when the receive path is cut
  assert_link_training_active_exit_reports_link_error: assert property (
      ltsm_state_q == LT_ACTIVE && state_changed &&
      $past(rdi_plStateSts) inside {STATUS_ACTIVE, STATUS_PMNAK} |->
        forceRdiLinkError || trainingTimedout
  );

  // Timeout with RDI Active always leads to that request a clock later
  assert_link_training_timeout_reports_link_error: assert property (
      $past(trainingTimedout &&
            rdi_plStateSts inside {STATUS_ACTIVE, STATUS_PMNAK}) |->
        forceRdiLinkError
  );

  // Mainband training results are stable through LINKINIT and ACTIVE. The
  // TX domain relies on a stable lane map while it counts beats.
  assert_link_training_training_results_held_on_up_link: assert property (
      ltsm_state inside {LT_LINKINIT, LT_ACTIVE} &&
      ltsm_state_q inside {LT_LINKINIT, LT_ACTIVE} |->
        $stable(phyCtrlIo_freqSel) && $stable(doLaneReversal) &&
        $stable(negotiatedBy8) && $stable(negotiatedPhyParamSettings_valid) &&
        $stable(negotiatedPhyParamSettings_bits_clockMode) &&
        $stable(negotiatedPhyParamSettings_bits_clockPhase) &&
        $stable(localTxFunctionalLanes)
  );

  // Rate and width are also stable while RDI is Active, regardless of the LTSM
  // state. The register block treats them as properties of the Link there.
  assert_link_training_rate_width_held_while_rdi_active: assert property (
      rdi_plStateSts inside {STATUS_ACTIVE, STATUS_PMNAK} &&
      $past(rdi_plStateSts) inside {STATUS_ACTIVE, STATUS_PMNAK} |->
        $stable(phyCtrlIo_freqSel) && $stable(localTxFunctionalLanes) &&
        $stable(remoteTxFunctionalLanes) && $stable(negotiatedBy8)
  );

  // Receiver lane map last changes before LINKSPEED, where the remote test
  // pattern clocks the map across the clock domains. The map is therefore
  // stable from LINKSPEED onwards, including LINKINIT, where the Receivers are
  // already on.
  assert_link_training_rx_lane_map_held_from_linkspeed: assert property (
      (currentState == 5'h13 && $past(currentState) == 5'h13 ||
       ltsm_state inside {LT_LINKINIT, LT_ACTIVE}) |->
        $stable(remoteTxFunctionalLanes) && $stable(negotiatedBy8)
  );

  // Lane map changes, and a reader window opens, only while the receive
  // gate is closed. RDI leaves Active with a closed gate (rdi_controller
  // `assert_rdi_rx_gate_closed_before_active_exit`), and the gate is requested
  // again only when RDI and the LTSM are both in Active (logical_phy
  // `assert_logical_phy_rx_gate_wanted_when_active`).
  wire rdi_up = rdi_plStateSts inside {STATUS_ACTIVE, STATUS_PMNAK};
  logic rx_gate_shut_q;
  wire rx_gate_shut = !rdi_up || rx_gate_shut_q && ltsm_state != LT_ACTIVE;
  always_ff @(posedge clk) rx_gate_shut_q <= rst || rx_gate_shut;

  assert_link_training_rx_lane_map_moves_while_gated: assert property (
      !$stable(remoteTxFunctionalLanes) || !$stable(negotiatedBy8) ||
      patternReaderIo_req_valid |-> rx_gate_shut
  );

  cover_link_training_rx_lane_map_moves: cover property (
      !$stable(remoteTxFunctionalLanes) && new_trigger_seen
  );

  // Training starts while RDI is still in Active, so training waits for the
  // gate
  cover_link_training_training_with_rx_gate_open: cover property (
      ltsm_state != LT_ACTIVE && !rx_gate_shut
  );

  // From ACTIVE the maps are also stable through PHYRETRAIN, so data in flight
  // at the end of Active observes the same map
  assert_link_training_lane_maps_held_in_retrain: assert property (
      ltsm_state == LT_PHYRETRAIN &&
          ltsm_state_q inside {LT_ACTIVE, LT_PHYRETRAIN} |->
        $stable(doLaneReversal) && $stable(negotiatedBy8) &&
        $stable(localTxFunctionalLanes)
  );

  // After LINKINIT and ACTIVE the map also holds in the first clock of the next
  // state. If that state turns the drivers off, they are off before the map
  // changes.
  assert_link_training_lane_map_held_after_link_init: assert property (
      $past(ltsm_state) inside {LT_LINKINIT, LT_ACTIVE} |->
        $stable({localTxFunctionalLanes, negotiatedBy8, doLaneReversal})
  );

  // The same applies if PHYRETRAIN ends without a training. If a training
  // follows, the map may change at once, because the last word was sent long
  // before.
  assert_link_training_lane_map_held_after_retrain: assert property (
      $past(ltsm_state) == LT_PHYRETRAIN &&
          ltsm_state inside {LT_RESET, LT_TRAINERROR} |->
        $stable({localTxFunctionalLanes, negotiatedBy8, doLaneReversal})
  );

  // No width write and no stuck-at Lane in LINKINIT or ACTIVE
  assert_link_training_no_width_write_on_up_link: assert property (
      ltsm_state inside {LT_LINKINIT, LT_ACTIVE} |->
        !widthWrite_txValid && !widthWrite_rxValid && !widthReset &&
        stuckAtLaneMask == '0
  );

  /////////////////////////////
  // Recalibration and Track //
  /////////////////////////////
  assert_link_training_recal_responder_only_in_active: assert property (
      recal_in_active == (ltsm_state == LT_ACTIVE)
  );

  // Requester of the local Receiver also runs only in ACTIVE. It requests
  // an adjustment of the remote Transmitter only if the remote die advertised
  // support.
  assert_link_training_recal_requester_only_in_active: assert property (
      rq_in_active == (ltsm_state == LT_ACTIVE) &&
      rq_tarr == negotiatedPhyParamSettings_bits_txAdjRuntime
  );

  assert_link_training_track_pattern_while_requested: assert property (
      ltsm_state == LT_ACTIVE && recalInProgress |->
        mbCtrlIo_txTrackEn && mbCtrlIo_txTrackPattern
  );

  // Track pattern starts after the local resp to the remote request has
  // left the die. A remote die that repeats the request before completion
  // receives a second resp, and the pattern still belongs to the first request.
  localparam int RECAL_RESPONDER_SENDER = 6;

  // Idle is never reported while a message is still pending, as logical_phy
  // proves (`assert_logical_phy_tx_idle_waits_for_channel`)
  assume_link_training_sideband_not_idle_after_send: assume property (
      sideband_tx_accepted |=> !sbCtrlIo_txIdle
  );
  logic track_resp_accepted_seen, track_resp_sent_seen, recal_resp_accepted,
      recal_resp_in_transit;
  sideband_tx_way_model u_recal_way (
    .clk, .rst, .gives(recal_resp_accepted), .taken(sbCtrlIo_txCount_taken),
    .left(sbCtrlIo_txCount_left), .word_pending(recal_resp_in_transit));
  assign recal_resp_accepted = oth_valid[RECAL_RESPONDER_SENDER] &&
      oth_ready[RECAL_RESPONDER_SENDER];

  // Exchange completes in the cycle after its resp, and that cycle must be
  // in Active
  wire recal_done_resp_accepted = recal_resp_accepted &&
      oth_data_6[39:32] == 8'h01;
  logic recal_resp_accepted_q;
  always_ff @(posedge clk) begin
    recal_resp_accepted_q <= !rst && recal_resp_accepted &&
        !recal_done_resp_accepted;
    if (rst || recal_done_resp_accepted || ltsm_state != LT_ACTIVE) begin
      {track_resp_accepted_seen, track_resp_sent_seen} <= '0;
    end else begin
      if (recal_resp_accepted_q) track_resp_accepted_seen <= 1'b1;
      if (track_resp_accepted_seen && !recal_resp_in_transit) begin
        track_resp_sent_seen <= 1'b1;
      end
    end
  end

  assert_link_training_track_starts_after_resp_sent: assert property (
      $rose(recalInProgress) |-> track_resp_sent_seen
  );

  // Pattern then starts without delay, independent of sideband traffic, and
  // continues until the remote die sends the done req. A done req received
  // before the local resp results in no pattern. A remote die sends no request
  // outside Active, and a request received there is not answered with a
  // pattern.
  logic track_done_req_seen;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state inside {LT_RESET, LT_SBINIT}) begin
      track_done_req_seen <= 1'b0;
    end else if (sbLaneIo_rx_valid &&
             is_track(sbLaneIo_rx_bits_data, TRACK_REQ, TRACK_DONE)) begin
      track_done_req_seen <= 1'b1;
    end else if (recal_done_resp_accepted) track_done_req_seen <= 1'b0;
  end

  assert_link_training_track_starts_without_delay: assert property (
      (ltsm_state == LT_ACTIVE && track_resp_sent_seen &&
          !track_done_req_seen)[*3] |->
        recalInProgress
  );

  cover_link_training_track_starts_with_busy_sideband: cover property (
      $rose(recalInProgress) && !sbCtrlIo_txIdle
  );

  // Otherwise Track is parked, and is Hi-Z on a terminated Link. The TX domain
  // selects the parking level.
  assert_link_training_track_parked_otherwise: assert property (
      track_parked |->
        mbCtrlIo_txTrackEn == !remoteRxTerminated && !mbCtrlIo_txTrackPattern
  );

  ////////////////
  // PHYRETRAIN //
  ////////////////
  assert_link_training_phyretrain_entry_conditions: assert property (
      ltsm_state == LT_PHYRETRAIN && state_changed |->
        (ltsm_state_q == LT_ACTIVE && $past(rdi_plStateSts) == STATUS_RETRAIN) ||
        (ltsm_state_q == LT_MBTRAIN &&
            $past(mbtrain_state) == MBTRAIN_TOPHYRETRAIN)
  );

  // All drivers are enabled, and the TX domain drives them low
  assert_link_training_lanes_low_in_phyretrain: assert property (
      ltsm_state == LT_PHYRETRAIN |->
        mbCtrlIo_txClkEn && mbCtrlIo_txValidEn && mbCtrlIo_txTrackEn &&
        !mbCtrlIo_txTrackPattern
  );

  assert_link_training_phy_in_retrain_set: assert property (
      (ltsm_state_q == LT_PHYRETRAIN |-> phy_in_retrain) and
      ($rose(phy_in_retrain) |-> ltsm_state_q == LT_PHYRETRAIN)
  );

  assert_link_training_phy_in_retrain_cleared: assert property (
      $fell(phy_in_retrain) |->
          $past(ltsm_state == LT_RESET || mbtrain_clear_retrain)
  );

  assert_link_training_retrain_handshake_only_in_phyretrain: assert property (
      prt_start == (ltsm_state == LT_PHYRETRAIN)
  );

  // After ACTIVE or PHYRETRAIN is left for TRAINERROR, neither state is
  // re-entered before RESET, so the handshake never restarts with previously
  // received messages
  logic retrain_path_lost_seen;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state == LT_RESET) retrain_path_lost_seen <= 1'b0;
    else if (ltsm_state == LT_TRAINERROR &&
        ltsm_state_q inside {LT_ACTIVE, LT_PHYRETRAIN}) begin
      retrain_path_lost_seen <= 1'b1;
    end
  end

  assert_link_training_no_handshake_restart_without_reset: assert property (
      retrain_path_lost_seen |-> !(ltsm_state inside {LT_ACTIVE, LT_PHYRETRAIN})
  );

  cover_link_training_train_error_from_active_or_retrain: cover property (
      retrain_path_lost_seen && $past(ltsm_state_q == LT_ACTIVE)
  );

  // Remote die starts the retrain once its RDI is in Retrain. The local RDI
  // may still be waiting for the local Receiver then, with the LTSM in ACTIVE,
  // so the remote req is accepted from ACTIVE onwards. The handshake answers
  // the req in PHYRETRAIN.
  assert_link_training_early_retrain_req_taken: assert property (
      retrain_start_req_received && accepts_retrain_req && !retrain_req_seen |->
          sbLaneIo_rx_ready
  );

  cover_link_training_retrain_req_in_active: cover property (
      retrain_start_req_received && ltsm_state == LT_ACTIVE
          ##[1:$] ltsm_state == LT_MBTRAIN
  );

  // Resp carries the resolution of both encodings, and the local encoding
  // is known only in PHYRETRAIN
  localparam int RETRAIN_RESPONDER_SENDER = 3;

  assert_link_training_retrain_resp_only_in_phyretrain: assert property (
      oth_valid[RETRAIN_RESPONDER_SENDER] &&
          oth_ready[RETRAIN_RESPONDER_SENDER] |->
        ltsm_state == LT_PHYRETRAIN
  );

  // Handshake receives no message before PHYRETRAIN, and receives a resp
  // only after it has sent its own req
  assert_link_training_retrain_handshake_messages_routed: assert property (
      (prt_req_rx_valid |-> ltsm_state == LT_PHYRETRAIN) and
      (prt_rsp_rx_valid |-> accepts_retrain_req)
  );

  cover_link_training_retrain_req_routed: cover property (prt_req_rx_valid);

  cover_link_training_retrain_resp_routed: cover property (prt_rsp_rx_valid);

  assert_link_training_retrain_exit_to_resolved_substate: assert property (
      ltsm_state == LT_MBTRAIN && ltsm_state_q == LT_PHYRETRAIN |->
        $past(prt_done && mbtrain_goto_valid &&
              mbtrain_goto == substate_of_encoding(prt_resolved))
  );

  assert_link_training_substate_target_only_at_exit: assert property (
      mbtrain_goto_valid |-> ltsm_state == LT_PHYRETRAIN && prt_done
  );

  ////////////////
  // TRAINERROR //
  ////////////////
  // Every state except SBINIT and RESET, where the sideband is not yet up,
  // enters TRAINERROR through the handshake or its timeout, and the timeout is
  // never early
  assert_link_training_train_error_entry_conditions: assert property (
      ltsm_state == LT_TRAINERROR && state_changed &&
          !(ltsm_state_q inside {LT_SBINIT, LT_RESET}) |->
        $past(te_remote || (te_send_req && (te_req_done || te_timer_expired)))
  );

  assert_link_training_te_resp_leads_to_train_error: assert property (
      te_send_req && te_req_done && ltsm_state != LT_TRAINERROR |=>
          ltsm_state == LT_TRAINERROR
  );

  assert_link_training_te_timeout_leads_to_train_error: assert property (
      te_send_req && te_timer_expired &&
          te_cycles_since_req_sent > handshakeTimeout &&
      ltsm_state != LT_TRAINERROR |=> ltsm_state == LT_TRAINERROR
  );

  cover_link_training_te_waits_without_timeout: cover property (
      te_send_req && handshakeTimeout == '0 &&
          te_cycles_since_req_sent == STATE_TIMEOUT_CYCLES
  );

  assert_link_training_te_req_sent_once: assert property (
      te_req_accepted |-> te_send_req && !te_req_accepted_seen
  );

  // Req always leaves the die, so the timeout always starts. The local
  // serializer drains independently of the remote die. While the sideband is
  // down or frozen, the sideband accepts no packet.
  assume_link_training_sideband_tx_accepts_eventually: assume property (
      sbLaneIo_tx_valid |-> s_eventually (sbLaneIo_tx_ready ||
        !sbLaneIo_tx_valid || sbCtrlIo_freezeAcceptingPackets)
  );

  assert_link_training_te_req_leaves: assert property (
      te_send_req |-> s_eventually (te_req_accepted_seen || !te_send_req)
  );

  assume_link_training_sideband_word_leaves: assume property (
      sbCtrlIo_txCount_taken != sbCtrlIo_txCount_left |->
        s_eventually $changed(sbCtrlIo_txCount_left)
  );

  assert_link_training_te_timer_starts: assert property (
      te_send_req && te_req_accepted_seen |->
          s_eventually (te_cycles_since_req_sent != '0 || !te_send_req)
  );

  assert_link_training_remote_te_req_honored: assert property (
      te_remote && !(ltsm_state inside {LT_RESET, LT_TRAINERROR}) |=>
        ltsm_state == LT_TRAINERROR
  );

  assert_link_training_te_req_states: assert property (
      te_send_req |->
        !(ltsm_state inside {LT_RESET, LT_SBINIT}) &&
        !(ltsm_state == LT_TRAINERROR && ltsm_state_q == LT_TRAINERROR)
  );

  // Start written after RDI came up requests full training
  logic full_training_by_start, full_training_by_start_q;
  assign full_training_by_start = !(ltsm_state inside {LT_RESET, LT_SBINIT,
      LT_TRAINERROR}) &&
                                  (full_training_by_start_q ||
                                      sw_start_rose &&
                                      is_link_up_status(rdi_plStateSts));
  always_ff @(posedge clk) begin
    full_training_by_start_q <= !rst &&
        full_training_by_start;
  end

  // Req is sent for a local error, for RDI in a down state, or for a Start
  // on an up Link. A Start written while a down Link is training therefore
  // changes nothing, and training continues.
  assert_link_training_te_req_has_cause: assert property (
      $rose(te_send_req) |->
        local_error_pending || $past(rdi_down) || full_training_by_start_q
  );

  // The same applies to the LinkError requested from RDI, which only a fatal
  // error, such a Start, or a TRAINERROR entered with RDI still up causes. A
  // fatal error repeats the request if RDI was leaving LinkError.
  assert_link_training_link_error_req_has_cause: assert property (
      $rose(forceRdiLinkError) |->
        fatalTrainingError || full_training_by_start_q ||
            ltsm_state == LT_TRAINERROR
  );

  cover_link_training_start_written_in_training: cover property (
      sw_start_rose && ltsm_state == LT_MBINIT &&
          !is_link_up_status(rdi_plStateSts) ##1
      ltsm_state == LT_MBTRAIN [->1] ##1 ltsm_state == LT_ACTIVE [->1]
  );

  // Remote request is accepted whenever the sideband is up. In TRAINERROR
  // the requested action has already been taken, but the remote die still waits
  // for the resp.
  assert_link_training_te_requests_heard: assert property (
      te_wake == !sideband_is_down
  );
  wire te_resp_window_in_te = ltsm_state == LT_TRAINERROR &&
      ltsm_state_q == LT_TRAINERROR &&
                              $rose(te_remote);

  cover_link_training_late_te_resp_sent: cover property (
      te_resp_window_in_te ##[1:$] $rose(te_resp_done)
  );

  cover_link_training_late_te_resp_after_sbinit: cover property (
      te_resp_window_in_te && te_from_sbinit ##[1:$] $rose(te_resp_done)
  );

  // Raw words have had no parity check, and their source and destination have
  // not been checked. A request with a parity error, an invalid source or a
  // wrong destination is ignored and reported as an error of the matching kind.
  wire te_req_parity_ok =
    sideband_packet_pkg::parity_good(sbLaneIo_rx_bits_data);
  wire te_req_route_ok =
    sbLaneIo_rx_bits_data[31:29] inside {3'b001, 3'b010, 3'b011} &&
    sbLaneIo_rx_bits_data[58:56] == 3'b110;
  wire te_req_ok = te_req_parity_ok && te_req_route_ok;
  wire raw_te_req_received = sbLaneIo_rx_valid && sideband_is_raw &&
      !sideband_is_down &&
    sideband_packet_pkg::is_msg(sbLaneIo_rx_bits_data, 8'hE5, 8'h00);

  assert_link_training_raw_te_req_accepted_if_good: assert property (
      $rose(te_remote) && $past(sideband_is_raw) |->
          $past(raw_te_req_received && te_req_ok)
  );

  assert_link_training_good_raw_te_req_heard: assert property (
      raw_te_req_received && te_req_ok |=> te_remote || ltsm_state == LT_RESET
  );

  assert_link_training_bad_raw_te_req_ignored: assert property (
      raw_te_req_received && !te_req_ok |->
          sb_raw_parity_error || sb_raw_route_error
  );

  // No other word is reported as an error, except errors that SBINIT itself
  // detects
  assert_link_training_raw_parity_error_reported: assert property (
      sb_raw_parity_error ==
        (sb_init_parity_error || raw_te_req_received && !te_req_parity_ok)
  );

  assert_link_training_raw_route_error_reported: assert property (
      sb_raw_route_error ==
        (sb_init_route_error ||
         raw_te_req_received && te_req_parity_ok && !te_req_route_ok)
  );

  cover_link_training_broken_te_req: cover property (
      raw_te_req_received && !te_req_parity_ok && ltsm_state == LT_TRAINERROR
  );

  cover_link_training_te_req_with_reserved_id: cover property (
      raw_te_req_received && te_req_parity_ok && !te_req_route_ok &&
          ltsm_state == LT_TRAINERROR
  );

  assert_link_training_te_resp_from_train_error: assert property (
      (te_send_resp |-> ltsm_state == LT_TRAINERROR) and
      (ltsm_state == LT_TRAINERROR && te_remote && !te_resp_done |->
          te_send_resp)
  );

  // RESET follows after all packets have been sent and RDI has completed
  // LinkError. An RDI that is still up, or that was requested to enter
  // LinkError, has not completed it.
  assert_link_training_train_error_exit_conditions: assert property (
      ltsm_state == LT_RESET && ltsm_state_q == LT_TRAINERROR |->
        $past(sbCtrlIo_allPacketsSent && rdi_plStateSts != STATUS_LINKERROR &&
              !is_link_up_status(rdi_plStateSts) && !forceRdiLinkError)
  );

  // RDI is therefore down throughout RESET. The Adapter's register requests
  // stop when RDI is down, and the sideband relies on no request being pending.
  assert_link_training_rdi_down_throughout_reset: assert property (
      ltsm_state == LT_RESET |-> !is_link_up_status(rdi_plStateSts)
  );

  // Same property for every entry path, on which logical_phy depends
  assert_link_training_packets_sent_before_reset: assert property (
      ltsm_state == LT_RESET && $past(ltsm_state) != LT_RESET |->
          $past(sbCtrlIo_allPacketsSent)
  );

  /////////////////////////
  // Progress assertions //
  /////////////////////////
  // The state timeout would turn a missed transition into a failed training,
  // and ACTIVE has no timeout. An error, RDI going down or a TRAINERROR
  // handshake takes priority.
  logic no_exit_cause;
  assign no_exit_cause = !local_error && !local_error_pending && !te_send_req &&
      !te_remote &&
                         !rdi_down_stops_training && !residency_timer_expired;

  assert_link_training_sbinit_done_to_mbinit: assert property (
      ltsm_state == LT_SBINIT && sbinit_done && !local_error && !te_send_req &&
        !te_remote && !residency_timer_expired &&
            rdi_plStateSts != STATUS_LINKERROR |=>
        ltsm_state == LT_MBINIT
  );

  assert_link_training_mbinit_done_to_mbtrain: assert property (
      ltsm_state == LT_MBINIT && mbinit_done && no_exit_cause |=>
          ltsm_state == LT_MBTRAIN
  );

  assert_link_training_mbtrain_done_to_linkinit: assert property (
      ltsm_state == LT_MBTRAIN && mbtrain_state == MBTRAIN_TOLINKINIT &&
          no_exit_cause |=>
        ltsm_state == LT_LINKINIT
  );

  assert_link_training_rdi_retrain_to_phyretrain: assert property (
      ltsm_state == LT_MBTRAIN && mbtrain_state == MBTRAIN_TOPHYRETRAIN &&
          no_exit_cause |=>
        ltsm_state == LT_PHYRETRAIN
  );

  assert_link_training_linkinit_to_active: assert property (
      ltsm_state == LT_LINKINIT && rdi_plStateSts == STATUS_ACTIVE &&
          no_exit_cause |=>
        ltsm_state == LT_ACTIVE
  );

  // RDI in Retrain moves ACTIVE to PHYRETRAIN, regardless of the requesting
  // side, unless a Start requests full training
  assert_link_training_active_to_phyretrain: assert property (
      ltsm_state == LT_ACTIVE && rdi_plStateSts == STATUS_RETRAIN &&
          no_exit_cause &&
        !full_training_by_start |=> ltsm_state == LT_PHYRETRAIN
  );

  assert_link_training_phyretrain_to_mbtrain: assert property (
      ltsm_state == LT_PHYRETRAIN && prt_done && no_exit_cause |=>
          ltsm_state == LT_MBTRAIN
  );
  logic te_handshake_complete;
  assign te_handshake_complete = ltsm_state == LT_TRAINERROR &&
      !forceRdiLinkError &&
                                 rdi_plStateSts != STATUS_LINKERROR &&
                                     !is_link_up_status(rdi_plStateSts);

  assert_link_training_train_error_stops_accepting: assert property (
      te_handshake_complete && (!te_remote || te_resp_done) |->
        sbCtrlIo_freezeAcceptingPackets
  );

  assert_link_training_train_error_to_reset: assert property (
      te_handshake_complete && sbCtrlIo_allPacketsSent |=>
          ltsm_state == LT_RESET
  );

  // RESET is never entered with the remote request unanswered, because the last
  // packet is sent only after no more packets are accepted
  assert_link_training_te_req_answered_before_reset: assert property (
      ltsm_state == LT_RESET && ltsm_state_q == LT_TRAINERROR &&
      $past(sbCtrlIo_freezeAcceptingPackets && !te_from_reset) |->
        $past(!te_remote || te_resp_done)
  );

  // Remote trigger received in RESET is retained until RESET ends, unless RDI
  // goes down in between. If RDI still has to enter a down state for a request
  // of the previous Link, RESET waits for that transition, which rdi_controller
  // completes (`assert_rdi_waits_down_move_ends`).
  logic remote_trigger_seen;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state != LT_RESET || rdi_down) remote_trigger_seen <= 1'b0;
    else if (sideband_trigger) remote_trigger_seen <= 1'b1;
  end

  assert_link_training_reset_to_sbinit: assert property (
      remote_trigger_seen && !rdi_down && pwrGood && locked_at_requested_rate &&
          rx_clock_returned &&
      !patternStopping && !rdi_downMovePending && min_reset_time_met |=>
        ltsm_state == LT_SBINIT
  );

  //////////////////////
  // Error escalation //
  //////////////////////
  assert_link_training_error_on_up_link_is_fatal: assert property (
      local_error && is_link_up_status(rdi_plStateSts) |=>
        fatalTrainingError && forceRdiLinkError
  );

  assert_link_training_recal_timeout_is_fatal: assert property (
      recal_timer_expired && is_link_up_status(rdi_plStateSts) |=>
        fatalTrainingError && forceRdiLinkError
  );

  cover_link_training_recal_init_timeout: cover property (
      recal_timer_expired && recal_init_req_pending && ltsm_state == LT_ACTIVE &&
          handshakeTimeout > 24'd2
  );

  cover_link_training_recal_done_timeout: cover property (
      recal_timer_expired && recal_done_req_pending && ltsm_state == LT_ACTIVE &&
          handshakeTimeout > 24'd2
  );

  cover_link_training_recal_timeout_in_retrain: cover property (
      recal_timer_expired && recal_done_req_pending &&
          ltsm_state == LT_PHYRETRAIN
  );

  cover_link_training_recal_without_timeout: cover property (
      recal_init_req_pending && handshakeTimeout == '0 &&
          recal_cycles_since_req_sent == STATE_TIMEOUT_CYCLES &&
      !fatalTrainingError
  );
  logic fatal_error_q;

  // Settings that the two sides cannot agree on are an internal error that no
  // retry resolves, so the error is immediately fatal, regardless of which side
  // started training
  assert_link_training_interop_fail_is_fatal: assert property (
      $rose(mbinit_interop_fail) |=> fatalTrainingError &&
        (forceRdiLinkError || $past(rdi_plStateSts) == STATUS_LINKERROR)
  );

  // Start written in RESET, in a TRAINERROR entered from RESET, or on an up
  // Link requires a full training, which begins at the next RESET exit unless
  // software clears Start
  wire start_on_up_link = sw_start_rose && is_link_up_status(rdi_plStateSts) &&
    !(ltsm_state inside {LT_RESET, LT_SBINIT, LT_TRAINERROR});
  logic full_training_pending;
  always_ff @(posedge clk) begin
    if (rst || reset_exit || !swStartLinkTraining) begin
      full_training_pending <= 1'b0;
    end else if (start_on_up_link || sw_start_rose && sideband_is_down) begin
      full_training_pending <= 1'b1;
    end
  end

  // Whether a trigger has occurred since the Link was last up, and the number
  // of RESET exits since the last trigger. A Start that takes an up Link down
  // counts from RESET onwards, including the retries of its training.
  wire training_requested = training_trigger ||
      ltsm_state == LT_RESET && full_training_pending;
  logic trigger_since_link_up_seen;
  logic [RETRY_W+1:0] reset_exit_count;
  always_ff @(posedge clk) begin
    if (rst) begin
      trigger_since_link_up_seen <= 1'b0;
      reset_exit_count <= '0;
    end else begin
      if (training_requested) trigger_since_link_up_seen <= 1'b1;
      else if (ltsm_state == LT_ACTIVE && state_changed) begin
        trigger_since_link_up_seen <= 1'b0;
      end
      if (training_trigger) reset_exit_count <= '0;
      else if (reset_exit && reset_exit_count != '1) begin
        reset_exit_count <= reset_exit_count + 1'b1;
      end
    end
  end

  assert_link_training_training_needs_trigger: assert property (
      reset_exit |-> $past(trigger_since_link_up_seen || training_requested)
  );

  cover_link_training_training_on_remote_pattern: cover property (
      sideband_trigger && !trigger_since_link_up_seen
          ##1 (!local_trigger && !swStartLinkTraining) [*1:$] ##0
      reset_exit
  );

  // Training requested by a Start or by the Adapter in RESET either completes,
  // is retried, or ends fatally. The LTSM never abandons such a training
  // silently, even if the remote die requested training first. RDI going down
  // ends the training, because RDI already shows this to the Adapter, but a
  // pending Start requests training again once RDI returns. Clearing Start also
  // ends the training.
  logic local_training_requested;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state == LT_ACTIVE || rdi_down ||
        (fatalTrainingError && !fatal_error_q) ||
        (ltsm_state == LT_RESET && sw_start_q && !swStartLinkTraining)) begin
      local_training_requested <= 1'b0;
    end else if (ltsm_state == LT_RESET &&
             (local_trigger ||
                 full_training_pending)) local_training_requested <= 1'b1;
  end

  // Adapter's request counts in every state, because RDI reports Reset
  // throughout training. The request may join a training that the remote die
  // started.
  logic adapter_training_requested;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state == LT_ACTIVE || rdi_down ||
        (fatalTrainingError && !fatal_error_q)) begin
      adapter_training_requested <= 1'b0;
    end else if (adapter_trigger) adapter_training_requested <= 1'b1;
  end
  wire locally_requested = local_training_requested ||
      adapter_training_requested;

  assert_link_training_requested_training_failure_reported: assert property (
      locally_requested && ltsm_state == LT_RESET && (min_reset_time_met ||
          cycles_in_reset >= resetMin) |=>
        (##[0:1] !(locally_requested && ltsm_state == LT_RESET && pwrGood &&
            locked_at_requested_rate &&
                   rx_clock_returned &&
                   !rdi_down && !patternStopping &&
                   !rdi_downMovePending)) or
        (##2 ltsm_state != LT_RESET)
  );

  cover_link_training_fatal_on_requested_training: cover property (
      local_training_requested && ltsm_state == LT_TRAINERROR
          ##1 !local_training_requested && fatalTrainingError
  );

  cover_link_training_fatal_after_joined_training: cover property (
      adapter_trigger && !local_training_requested && ltsm_state == LT_MBTRAIN
          ##[1:$]
      adapter_training_requested && !local_training_requested &&
          ltsm_state == LT_TRAINERROR && state_changed ##1
      fatalTrainingError
  );

  // Software programs how often a failed training restarts automatically. The
  // retry amount applies from the trigger, so these assertions exclude a
  // training during which the amount changed. Each write of Start counts for
  // one training, as does each NOP to Active transition of the Adapter. A
  // trigger during a training belongs to that training. In RESET a trigger is
  // retained until training begins, even if software clears Start. Incompatible
  // settings end training without a retry
  // (`assert_link_training_interop_fail_is_fatal`).
  logic start_taken_seen, adapter_trigger_pending, trigger_held_in_reset,
      training_episode_active, retry_amount_stable;
  logic [RETRY_W-1:0] retry_amount_q;
  logic [RETRY_W:0] training_run_count;
  wire start_taken = start_taken_seen || reset_exit && sw_start_q;
  wire trigger_pending = swStartLinkTraining && !start_taken ||
      adapter_trigger_pending ||
                         remote_trigger_seen || training_trigger ||
                             trigger_held_in_reset;
  wire rdi_went_down = rdi_down && (!rdi_down_q ||
    rdi_plStateSts == STATUS_LINKERROR &&
        $past(rdi_plStateSts) != STATUS_LINKERROR);
  wire retry_amount_known = retry_amount_stable &&
      retry_amount_q == retryTrainingAmt;
  wire final_run = training_run_count == {1'b0, retryTrainingAmt} + 1'b1;
  wire training_run_failed = ltsm_state == LT_TRAINERROR && state_changed &&
      training_episode_active;
  always_ff @(posedge clk) begin
    retry_amount_q <= retryTrainingAmt;
    if (rst) begin
      start_taken_seen <= 1'b0;
      adapter_trigger_pending <= 1'b0;
      trigger_held_in_reset <= 1'b0;
      training_episode_active <= 1'b0;
      retry_amount_stable <= 1'b1;
      training_run_count <= '0;
    end else begin
      start_taken_seen <= swStartLinkTraining && start_taken;
      trigger_held_in_reset <= ltsm_state == LT_RESET && !rdi_down &&
          trigger_pending;
      if (rdi_went_down || reset_exit || ltsm_state == LT_ACTIVE) begin
        adapter_trigger_pending <= 1'b0;
      end else if (adapter_trigger &&
               !(training_episode_active &&
                   !(ltsm_state inside {LT_RESET, LT_TRAINERROR}))) begin
        adapter_trigger_pending <= 1'b1;
      end
      if (ltsm_state == LT_ACTIVE || rdi_went_down || mbinit_interop_fail ||
          training_run_failed && final_run && retry_amount_known) begin
        training_episode_active <= 1'b0;
      end else if (reset_exit) training_episode_active <= 1'b1;
      if (reset_exit) begin
        training_run_count <= training_episode_active ?
        training_run_count + 1'b1 : (RETRY_W + 1)'(1);
      end
      if (retry_amount_q != retryTrainingAmt && (training_episode_active ||
          trigger_pending)) begin
        retry_amount_stable <= 1'b0;
      end else if (!training_episode_active && !trigger_pending) begin
        retry_amount_stable <= 1'b1;
      end
    end
  end

  assert_link_training_retry_after_failed_training: assert property (
      training_episode_active && retry_amount_known && ltsm_state == LT_RESET &&
          !rdi_down && pwrGood &&
      locked_at_requested_rate && rx_clock_returned && !patternStopping &&
          !rdi_downMovePending &&
      min_reset_time_met |=> ltsm_state == LT_SBINIT
  );

  assert_link_training_retry_stops_at_limit: assert property (
      reset_exit && retry_amount_known |->
          $past(training_episode_active || trigger_pending)
  );

  assert_link_training_retry_last_failure_reported: assert property (
      training_run_failed && final_run && retry_amount_known &&
          locally_requested && !$past(rdi_down) |->
        fatalTrainingError
  );

  assert_link_training_retry_earlier_failures_unreported: assert property (
      $rose(fatalTrainingError) && $past(training_episode_active &&
          !is_link_up_status(rdi_plStateSts)) &&
      !$past(mbinit_interop_fail) && retry_amount_known |->
        training_run_failed && final_run
  );

  cover_link_training_retry_none_programmed: cover property (
      training_run_failed && final_run && retry_amount_known &&
          retryTrainingAmt == '0 && local_training_requested
  );

  cover_link_training_retry_all_used: cover property (
      training_run_failed && final_run && retry_amount_known &&
          retryTrainingAmt == '1 && local_training_requested
  );

  assert_link_training_start_on_up_link_forces_error: assert property (
      start_on_up_link |=> forceRdiLinkError
  );

  // ACTIVE never answers that Start with a retrain, which would keep the Link
  // up and is the function of the other bit. A retrain already in progress
  // continues until RDI is in LinkError.
  assert_link_training_start_on_up_link_full_training: assert property (
      full_training_pending && $past(full_training_pending) &&
          ltsm_state_q == LT_ACTIVE |->
        ltsm_state != LT_PHYRETRAIN
  );

  cover_link_training_full_retraining_by_start: cover property (
      full_training_pending && ltsm_state == LT_ACTIVE
          ##1 ltsm_state == LT_TRAINERROR ##[1:$]
      reset_exit
  );

  assert_link_training_rdi_down_until_trained: assert property (
      ltsm_state inside {LT_RESET, LT_SBINIT, LT_MBINIT} |->
          !is_link_up_status(rdi_plStateSts)
  );

  assert_link_training_rdi_down_ends_up_link: assert property (
      link_up_seen && is_down_status(rdi_plStateSts) &&
      !(ltsm_state inside {LT_RESET, LT_SBINIT, LT_TRAINERROR}) |->
        ##[0:2] (te_send_req || ltsm_state == LT_TRAINERROR)
  );
  logic rdi_down_seen;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state == LT_SBINIT) rdi_down_seen <= 1'b0;
    else if ($past(is_link_up_status(rdi_plStateSts)) &&
        !is_link_up_status(rdi_plStateSts)) begin
      rdi_down_seen <= 1'b1;
    end
  end

  assert_link_training_up_link_lost_needs_reset: assert property (
      ltsm_state == LT_ACTIVE && state_changed |-> !rdi_down_seen
  );

  // TRAINERROR takes the Link down, so RDI must not remain up. The Active
  // handshake of RDI can complete in the cycle in which the LTSM gives up, with
  // no error remaining to be observed.
  assert_link_training_train_error_takes_rdi_down: assert property (
      ltsm_state == LT_TRAINERROR && is_link_up_status(rdi_plStateSts) |=>
        forceRdiLinkError || rdi_plStateSts == STATUS_LINKERROR
  );

  cover_link_training_rdi_active_as_training_ends: cover property (
      ltsm_state == LT_TRAINERROR && state_changed &&
          is_link_up_status(rdi_plStateSts) &&
      !is_link_up_status($past(rdi_plStateSts))
  );

  // RDI in LinkError stops training immediately, even before the Link was ever
  // up, and assert_link_training_train_error_exit_conditions keeps the LTSM in
  // TRAINERROR until RDI leaves LinkError
  assert_link_training_link_error_stops_training: assert property (
      rdi_plStateSts == STATUS_LINKERROR && has_state_timeout(ltsm_state) |->
        ##[0:2] (te_send_req || ltsm_state == LT_TRAINERROR)
  );

  // Training interrupted by LinkReset, Disabled or LinkError does not reach
  // LINKINIT. RDI remains idle, because the next Link must be newly trained.
  assert_link_training_rdi_down_blocks_linkinit: assert property (
      rdi_down |=> !(ltsm_state == LT_LINKINIT && state_changed)
  );

  // LinkReset and Disabled also stop training, after SBINIT has completed. The
  // remote die is then informed from MBINIT through the TRAINERROR handshake.
  assert_link_training_rdi_down_stops_training: assert property (
      rdi_down && has_state_timeout(ltsm_state) && ltsm_state != LT_SBINIT |->
        ##[0:2] (te_send_req || ltsm_state == LT_TRAINERROR)
  );

  cover_link_training_rdi_down_during_sbinit: cover property (
      rdi_plStateSts inside {STATUS_LINKRESET, STATUS_DISABLED} &&
          ltsm_state == LT_SBINIT &&
      sbinit_done ##1 ltsm_state == LT_MBINIT ##[0:2] te_send_req
  );

  assert_link_training_rdi_down_while_training_runs: assert property (
      rdi_plStateSts == STATUS_RESET && $past(rdi_down) |->
          !has_state_timeout($past(ltsm_state))
  );

  cover_link_training_rdi_down_in_training: cover property (
      rdi_plStateSts inside {STATUS_LINKRESET, STATUS_DISABLED} && rdi_down_q &&
      ltsm_state == LT_MBTRAIN
  );

  assert_link_training_link_error_in_reset: assert property (
      ltsm_state == LT_RESET && rdi_plStateSts == STATUS_LINKERROR |=>
        ltsm_state == LT_TRAINERROR
  );

  assert_link_training_train_error_from_reset_has_cause: assert property (
      ltsm_state == LT_TRAINERROR && ltsm_state_q == LT_RESET |->
        $past(rdi_plStateSts) == STATUS_LINKERROR
  );

  // No training was in progress, so RDI going down there is not reported as a
  // local failure
  assert_link_training_no_failure_from_reset: assert property (
      ltsm_state_q inside {LT_RESET, LT_SBINIT} && $past(rdi_down) |->
        !$rose(fatalTrainingError)
  );

  cover_link_training_train_error_from_reset: cover property (
      te_from_reset ##1 ltsm_state == LT_RESET ##[1:$] reset_exit
  );

  cover_link_training_start_before_rdi_down: cover property (
      ltsm_state == LT_RESET && full_training_pending ##1 te_from_reset ##[1:$]
        full_training_pending && ltsm_state == LT_RESET ##1 reset_exit
  );

  cover_link_training_start_after_rdi_down: cover property (
      te_from_reset && sw_start_rose
          ##[1:$] full_training_pending && ltsm_state == LT_RESET ##1 reset_exit
  );

  // Fatal error, which is the source of pl_trainerror, holds until RDI
  // leaves LinkError for Reset
  logic fatal_link_error_seen;
  always_ff @(posedge clk) begin
    if (rst) begin
      fatal_error_q <= 1'b0;
      fatal_link_error_seen <= 1'b0;
    end else begin
      fatal_error_q <= fatalTrainingError;
      fatal_link_error_seen <= fatalTrainingError &&
                               (fatal_link_error_seen ||
                                   rdi_plStateSts == STATUS_LINKERROR);
    end
  end

  assert_link_training_fatal_error_held: assert property (
      fatal_error_q && !fatalTrainingError |->
        $past(fatal_link_error_seen && rdi_plStateSts == STATUS_RESET)
  );

  // Error log has a bit for a state timeout, so the fatal error reports
  // whether a timeout caused it, for as long as the fatal error is asserted. An
  // unanswered TRAINERROR handshake has a different cause.
  logic timed_out_seen;
  always_ff @(posedge clk) begin
    if (rst || ltsm_state == LT_TRAINERROR) timed_out_seen <= 1'b0;
    else if (has_state_timeout(ltsm_state) && !te_send_req &&
        residency_timer_expired) begin
      timed_out_seen <= 1'b1;
    end
  end

  assert_link_training_fatal_reason_reported: assert property (
      $rose(fatalTrainingError) |-> fatalIsTimeout == $past(timed_out_seen)
  );

  assert_link_training_fatal_reason_held: assert property (
      fatal_error_q && fatalTrainingError |-> $stable(fatalIsTimeout)
  );

  cover_link_training_fatal_timeout: cover property (
      $rose(fatalTrainingError) && fatalIsTimeout &&
          !is_link_up_status(rdi_plStateSts)
  );

  cover_link_training_fatal_timeout_on_up_link: cover property (
      $rose(fatalTrainingError) && fatalIsTimeout &&
          is_link_up_status(rdi_plStateSts)
  );

  // Remote die also stops responding, and the first cause is recorded
  cover_link_training_fatal_unanswered_handshake: cover property (
      $rose(fatalTrainingError) && !fatalIsTimeout && $past(trainingTimedout)
  );

  assert_link_training_link_error_requested_until_entered: assert property (
      fatal_error_q && fatalTrainingError && !fatal_link_error_seen &&
      $past(rdi_plStateSts) != STATUS_LINKERROR |-> forceRdiLinkError
  );

  ////////////
  // Covers //
  ////////////
  cover_link_training_active_reached: cover property (
      ltsm_state == LT_ACTIVE && state_changed
  );

  cover_link_training_retry_second: cover property (
      reset_exit && reset_exit_count == 2
  );

  cover_link_training_retry_final: cover property (
      reset_exit && reset_exit_count == 3
  );

  cover_link_training_fatal_episode: cover property (
      $rose(fatalTrainingError) && !is_link_up_status(rdi_plStateSts)
  );

  cover_link_training_fatal_error_cleared: cover property (
      fatal_error_q && !fatalTrainingError
  );

  cover_link_training_fatal_on_up_link: cover property (
      $rose(fatalTrainingError) && is_link_up_status(rdi_plStateSts)
  );

  cover_link_training_sbinit_timeout: cover property (
      ltsm_state == LT_TRAINERROR && ltsm_state_q == LT_SBINIT
  );

  cover_link_training_te_resp_sent: cover property (
      ltsm_state == LT_TRAINERROR && state_changed && $past(te_req_done)
  );

  cover_link_training_te_handshake_timeout: cover property (
      ltsm_state == LT_TRAINERROR && state_changed &&
          $past(te_send_req && !te_req_done &&
                                                            !te_remote)
  );

  cover_link_training_train_error_by_remote: cover property (
      ltsm_state == LT_TRAINERROR && state_changed &&
                                     $past(te_remote && !te_send_req)
  );

  cover_link_training_train_error_to_reset: cover property (
      ltsm_state == LT_RESET && ltsm_state_q == LT_TRAINERROR
  );

  cover_link_training_retrain_from_active: cover property (
      ltsm_state == LT_PHYRETRAIN && ltsm_state_q == LT_ACTIVE
  );

  cover_link_training_retrain_from_mbtrain: cover property (
      ltsm_state == LT_PHYRETRAIN && ltsm_state_q == LT_MBTRAIN
  );

  cover_link_training_retrain_to_speedidle: cover property (
      mbtrain_goto_valid && mbtrain_goto == GOTO_SPEEDIDLE
  );

  cover_link_training_retrain_to_txselfcal: cover property (
      mbtrain_goto_valid && mbtrain_goto == GOTO_TXSELFCAL
  );

  cover_link_training_retrain_to_repair: cover property (
      mbtrain_goto_valid && mbtrain_goto == GOTO_REPAIR
  );

  cover_link_training_active_again: cover property (
      ltsm_state == LT_ACTIVE && state_changed && $past(phy_in_retrain) == 1'b0 &&
          link_up_seen
  );

  cover_link_training_start_on_up_link: cover property (
      sw_start_rose && is_link_up_status(rdi_plStateSts) &&
          ltsm_state == LT_ACTIVE
  );

  cover_link_training_up_link_lost: cover property (
      ltsm_state == LT_TRAINERROR && state_changed && ltsm_state_q == LT_ACTIVE &&
      $past(is_down_status(rdi_plStateSts))
  );

  cover_link_training_track_parked_after_pattern: cover property (
      track_parked && ltsm_state_q == LT_ACTIVE && $past(recalInProgress)
  );

  cover_link_training_timer_paused: cover property (
      substate_paused && has_state_timeout(ltsm_state) && state_cycles != '0
  );

  cover_link_training_link_error_during_training: cover property (
      ltsm_state == LT_TRAINERROR && state_changed &&
          ltsm_state_q == LT_MBTRAIN && !link_up_seen &&
      $past(rdi_plStateSts == STATUS_LINKERROR)
  );

  // SBINIT has no handshake, so LinkError there leads directly to TRAINERROR
  cover_link_training_link_error_during_sbinit: cover property (
      ltsm_state == LT_TRAINERROR && state_changed && ltsm_state_q == LT_SBINIT &&
      $past(rdi_plStateSts == STATUS_LINKERROR)
  );

  cover_link_training_train_error_held: cover property (
      ltsm_state == LT_TRAINERROR && ltsm_state_q == LT_TRAINERROR &&
      rdi_plStateSts == STATUS_LINKERROR
  );

  assert_link_training_x16_link_no_x4_code: assert property (
      (ltsm_state == LT_LINKINIT || ltsm_state == LT_ACTIVE) && !negotiatedBy8 |->
        !(localTxFunctionalLanes inside {3'b100, 3'b101})
  );

  assert_link_training_x8_link_no_upper_code: assert property (
      (ltsm_state == LT_LINKINIT || ltsm_state == LT_ACTIVE) && negotiatedBy8 |->
        localTxFunctionalLanes != 3'b010
  );

endmodule

bind LinkTrainingSMView link_training_sm_fv #(
  .RETRY_W($bits(retryTrainingAmt))
) u_fv (.*);
