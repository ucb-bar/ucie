// Wrapper with the injected faults replaces the design if it is enabled
`ifdef FAULT_WRAPPER
`define LOGICAL_PHY FaultyLogicalPhy
`else
`define LOGICAL_PHY LogicalPhy
`endif

// Connects the pins of the design to the interfaces of the testbench
module logical_phy_pins (
  testbench_clock_if clocks,
  control_if control,
  rdi_if rdi,
  word_port_if words,
  phy_port_if phy_pins,
  sideband_serial_if from_remote,
  output logic transmit_clock_out,
  output logic receive_clock_out,
  output logic sideband_clock,
  output logic sideband_first,
  output logic sideband_second,
  output logic sideband_strobe_enable,
  output logic [3:0] rate_requested,
  output logic rate_request,
  output logic local_clock_request
);
  timeunit 1ns;
  timeprecision 100fs;

  import mainband_pkg::*;
  import training_types_pkg::*;

  localparam int unsigned DATA_BITS = 8 * verif_cfg_pkg::N_BYTES;
  localparam int unsigned CONFIG_BITS = verif_cfg_pkg::NC;

  phy_parameters_s local_side;
  phy_parameters_s negotiated;
  logic [3:0] negotiated_rate;
  logic transmit_reset;
  logic receive_reset;
  logic has_lock;

  assign local_side = control.local_parameters;
  assign negotiated.maximum_rate = data_rate_e'(negotiated_rate);
  assign negotiated.reserved = '0;
  assign control.negotiated = negotiated;

  // PHY may report a lost lock while it responds to a request
  assign has_lock = phy_pins.keep_previous_lock ? phy_pins.previous_lock :
                                        phy_pins.show_lock & phy_pins.local_lock;

  word_clock_reset transmit_reset_release (
    .word_clock (words.transmit_clock),
    .reset (clocks.reset),
    .word_reset (transmit_reset)
  );
  word_clock_reset receive_reset_release (
    .word_clock (words.receive_clock),
    .reset (clocks.reset),
    .word_reset (receive_reset)
  );

  // Agent's configuration bus is as wide as the widest one of the spec, and
  // the design has no pins for the upper bits
  if (CONFIG_BITS < layer_types_pkg::CONFIG_WIDTH_MAX)
  begin : gen_unused_config_pins
    assign rdi.pl_cfg[layer_types_pkg::CONFIG_WIDTH_MAX-1:CONFIG_BITS] = '0;
  end

  assign rdi.pl_retimer_crd = 0;
  assign rdi.pl_cerror = 0;
  assign rdi.pl_nferror = 0;

  // Event lasts for one cycle, and the software log keeps it. A new
  // training starts without an event
  localparam logic [3:0] SBINIT_CODE = 1;
  logic is_timeout_held = 0;
  assign control.has_sideband_timeout =
      is_timeout_held || control.sideband_timeout_event;
  always @(posedge clocks.clock)
    if (control.sideband_timeout_event === 1) is_timeout_held <= 1;
    else if (clocks.reset || control.link_state === SBINIT_CODE)
      is_timeout_held <= 0;

  `LOGICAL_PHY dut (
    .clock (clocks.clock),
    .reset (clocks.reset),
    .io_rdi_txLclk (transmit_clock_out),
    .io_rdi_rxLclk (receive_clock_out),
    .io_rdi_lpIrdy (rdi.lp_irdy),
    .io_rdi_lpValid (rdi.lp_valid),
    .io_rdi_lpData (rdi.lp_data[DATA_BITS-1:0]),
    .io_rdi_plTrdy (rdi.pl_trdy),
    .io_rdi_plValid (rdi.pl_valid),
    .io_rdi_plData (rdi.pl_data[DATA_BITS-1:0]),
    .io_rdi_lpStateReq (rdi.lp_state_req),
    .io_rdi_lpLinkError (rdi.lp_linkerror),
    .io_rdi_plStateSts (rdi.pl_state_sts),
    .io_rdi_plInbandPres (rdi.pl_inband_pres),
    .io_rdi_plError (rdi.pl_error),
    .io_rdi_plTrainError (rdi.pl_trainerror),
    .io_rdi_plPhyInRecenter (rdi.pl_phyinrecenter),
    .io_rdi_plStallReq (rdi.pl_stallreq),
    .io_rdi_lpStallAck (rdi.lp_stallack),
    .io_rdi_plSpeedmode (rdi.pl_speedmode),
    .io_rdi_plMaxSpeedmode (rdi.pl_max_speedmode),
    .io_rdi_plLnkCfg (rdi.pl_lnk_cfg),
    .io_rdi_plClkReq (rdi.pl_clk_req),
    .io_rdi_lpClkAck (rdi.lp_clk_ack),
    .io_rdi_lpWakeReq (rdi.lp_wake_req),
    .io_rdi_plWakeAck (rdi.pl_wake_ack),
    .io_rdi_plCfg (rdi.pl_cfg[CONFIG_BITS-1:0]),
    .io_rdi_plCfgVld (rdi.pl_cfg_vld),
    .io_rdi_plCfgCrd (rdi.pl_cfg_crd),
    .io_rdi_lpCfg (rdi.lp_cfg[CONFIG_BITS-1:0]),
    .io_rdi_lpCfgVld (rdi.lp_cfg_vld),
    .io_rdi_lpCfgCrd (rdi.lp_cfg_crd),
    .io_ctrl_pwrGood (control.power_good),
    .io_ctrl_retryTrainingAmt (control.retry_amount),
    .io_ctrl_repairClkBypass (control.skips_clock_check),
    .io_ctrl_localPhyParamSettings_valid (1'b1),
    .io_ctrl_localPhyParamSettings_bits_voltageSwing (local_side.voltage_swing),
    .io_ctrl_localPhyParamSettings_bits_maxDataRate (local_side.maximum_rate),
    .io_ctrl_localPhyParamSettings_bits_clockMode (local_side.requests_running_clock),
    .io_ctrl_localPhyParamSettings_bits_clockPhase (local_side.requests_quarter_rate),
    .io_ctrl_localPhyParamSettings_bits_ucieSx8 (local_side.is_x8),
    .io_ctrl_localPhyParamSettings_bits_sbFeatExt (local_side.has_sideband_extensions),
    .io_ctrl_localPhyParamSettings_bits_txAdjRuntime (local_side.adjusts_at_runtime),
    .io_ctrl_localPhyParamSettings_bits_moduleId (local_side.module_id),
    .io_ctrl_linkTrainingParameters_clockPhase ('0),
    .io_ctrl_linkTrainingParameters_dataPattern (
        {2'b0, control.setup_sends_lane_id}),
    .io_ctrl_linkTrainingParameters_validPattern ('0),
    .io_ctrl_linkTrainingParameters_patternMode (control.setup_is_burst_mode),
    .io_ctrl_linkTrainingParameters_iterationCount (control.setup_iterations),
    .io_ctrl_linkTrainingParameters_idleCount (control.setup_idle_ui),
    .io_ctrl_linkTrainingParameters_burstCount (control.setup_burst_ui),
    .io_ctrl_linkTrainingParameters_maxErrorThreshold (
      control.setup_error_threshold),
    .io_ctrl_linkTrainingParameters_comparisonMode (control.setup_is_aggregate),
    .io_ctrl_swStartLinkTraining (control.starts_training),
    .io_ctrl_remoteLinkErrorLogged (control.remote_error_logged),
    .io_rxDrop (control.drops_received),
    .io_ctrl_phyInitControl (control.pause_place),
    .io_ctrl_resumeTrainingPending (control.resumes_training),
    .io_ctrl_trainingPaused (control.is_paused),
    .io_ctrl_resumeTrainingDone (control.has_resumed),
    .io_ctrl_linkOpParamOverride (control.overrides_tests),
    .io_ctrl_maxErrorThresholdPerLane (control.lane_error_threshold),
    .io_ctrl_rxCompareLaneMask (control.masked_lanes[verif_cfg_pkg::N_LANES-1:0]),
    .io_ctrl_remoteRxTerminated (control.is_remote_terminated),
    .io_ctrl_remoteRxPostambleWords (control.postamble_words),
    .io_ctrl_txWordsInPhy (control.words_sent_most),
    .io_ctrl_rxWordsInPhy (control.words_held_most),
    .io_ctrl_txClkParkLow (control.parks_clock_low),
    .io_ctrl_targetWidthCode (control.target_width),
    .io_ctrl_txEqEnable (control.requests_equalizer),
    .io_ctrl_rxTermEnable (control.is_receiver_terminated),
    .io_ctrl_changeInRuntimeLinkCtrlRegsDetected (control.has_runtime_change),
    .io_ctrl_runtimeLinkCtrlBusyBit (control.is_runtime_test_busy),
    .io_ctrl_runtimeRequestForRepair (control.requests_repair),
    .io_ctrl_runtimeLaneRepairId (control.repair_lane),
    .io_ctrl_injectStuckAt (control.injects_fault),
    .io_ctrl_trainerCtrl_swJobsEn (control.software_tunes),
    .io_ctrl_trainerCtrl_hwFullRate (control.lifts_rate_cap),
    .io_ctrl_trainerCtrl_autoFinishEn (control.software_uses_watermark),
    .io_ctrl_trainerCtrl_finishWatermark (control.software_watermark),
    .io_ctrl_trainerCtrl_timeoutCycles (control.state_timeout),
    .io_ctrl_trainerCtrl_job_valid (control.software_job_valid),
    .io_ctrl_trainerCtrl_job_bits_testKind (control.software_job_is_sweep),
    .io_ctrl_trainerCtrl_job_bits_clockPhase (control.software_job_phase),
    .io_ctrl_trainerCtrl_job_bits_substate (control.software_job_step),
    .io_ctrl_trainerCtrl_finish (control.software_finish),
    .io_ctrl_trainerCtrl_abort (control.software_abort),
    .io_ctrl_trainerCtrl_repeat (control.software_repeat),
    .io_ctrl_trainerCtrl_fail (control.software_fail),
    .io_ctrl_trainerCtrl_phaseDone (control.software_phase_done),
    .io_ctrl_trainerCtrl_fifoPop (control.software_takes_result),
    .io_ctrl_trainerCtrl_swCalDone (control.software_calibration_done),
    .io_ctrl_trainerCtrl_ourEdges_left (control.software_left_edge),
    .io_ctrl_trainerCtrl_ourEdges_right (control.software_right_edge),
    .io_ctrl_trainerStatus_jobTaken (control.software_job_taken),
    .io_ctrl_trainerStatus_jobBusy (control.software_job_busy),
    .io_ctrl_trainerStatus_swActive (control.software_is_active),
    .io_ctrl_trainerStatus_waitingForJob (control.software_waits_for_job),
    .io_ctrl_trainerStatus_sweepWaiting (control.software_sweep_waits),
    .io_ctrl_trainerStatus_phaseReq_valid (control.software_phase_requested),
    .io_ctrl_trainerStatus_phaseReq_bits (),
    .io_ctrl_trainerStatus_txHold (control.software_holds_tx),
    .io_ctrl_trainerStatus_rxHold (control.software_holds_rx),
    .io_ctrl_trainerStatus_refused (control.software_job_refused),
    .io_ctrl_trainerStatus_overflow (control.software_has_overflow),
    .io_ctrl_trainerStatus_calPending (control.software_calibration_requested),
    .io_ctrl_trainerStatus_fifoLevel (),
    .io_ctrl_trainerStatus_substate (),
    .io_ctrl_trainerStatus_residencyLeft (),
    .io_ctrl_trainerStatus_remoteEdges_valid
      (control.software_sees.has_edges),
    .io_ctrl_trainerStatus_remoteEdges_bits_left
      (control.software_sees.left_edge),
    .io_ctrl_trainerStatus_remoteEdges_bits_right
      (control.software_sees.right_edge),
    .io_ctrl_trainerStatus_remoteSwing_valid
      (control.software_sees.has_swing),
    .io_ctrl_trainerStatus_remoteSwing_bits
      (control.software_sees.swing),
    .io_ctrl_trainerStatus_result_valid (control.software_result_valid),
`ifdef MODULE_X8
    .io_ctrl_trainerStatus_result_bits_passVec (
      {control.software_result_lanes[19:16],
       control.software_result_lanes[7:0]}),
`else
    .io_ctrl_trainerStatus_result_bits_passVec
      (control.software_result_lanes),
`endif
    .io_ctrl_trainerStatus_result_bits_aggregatePass
      (control.software_result_passes),
    .io_ctrl_trainerStatus_result_bits_seq (),
    .io_ctrl_trainerStatus_result_bits_isRemote
      (control.software_result_is_remote),
    .io_ctrl_rxRecalCtrl_enable (control.recal_enable),
    .io_ctrl_rxRecalCtrl_start (control.recal_start),
    .io_ctrl_rxRecalCtrl_adjust_valid (control.recal_adjust),
    .io_ctrl_rxRecalCtrl_adjust_bits (control.recal_adjustment),
    .io_ctrl_rxRecalCtrl_finish (control.recal_finish),
    .io_ctrl_rxRecalStatus_busy (control.recal_busy),
    .io_ctrl_rxRecalStatus_tracking (control.recal_is_tracking),
    .io_ctrl_rxRecalStatus_adjustPending (control.recal_is_adjusting),
    .io_ctrl_rxRecalStatus_lastStatus (control.recal_last_status),
    .io_ctrl_rxRecalStatus_timedOut (control.recal_timed_out),
    .io_ctrl_timers_handshakeTimeout (control.handshake_timeout),
    .io_ctrl_timers_resetMin (control.reset_minimum),
    .io_ctrl_timers_linkErrorMin (control.linkerror_minimum),
    .io_status_ltState (control.link_state),
    .io_status_currentState (control.training_step),
    .io_status_trainingTimedout (control.has_timed_out),
    .io_status_clearRuntimeLinkCtrlBusyBit (control.ends_runtime_test),
    .io_status_fatalTrainingError (control.has_fatal_error),
    .io_status_negotiatedPhyParamSettings_valid (control.has_negotiated),
    .io_status_negotiatedPhyParamSettings_bits_voltageSwing (
      negotiated.voltage_swing),
    .io_status_negotiatedPhyParamSettings_bits_maxDataRate (negotiated_rate),
    .io_status_negotiatedPhyParamSettings_bits_clockMode (
      negotiated.requests_running_clock),
    .io_status_negotiatedPhyParamSettings_bits_clockPhase (
      negotiated.requests_quarter_rate),
    .io_status_negotiatedPhyParamSettings_bits_ucieSx8 (negotiated.is_x8),
    .io_status_negotiatedPhyParamSettings_bits_sbFeatExt (
      negotiated.has_sideband_extensions),
    .io_status_negotiatedPhyParamSettings_bits_txAdjRuntime (
      negotiated.adjusts_at_runtime),
    .io_status_negotiatedPhyParamSettings_bits_moduleId (negotiated.module_id),
    .io_status_linkWidth (control.link_width),
    .io_status_freqSel (control.rate_select),
    .io_status_doLaneReversal (control.is_reversed),
    .io_status_widthDegraded (control.is_degraded),
    .io_status_widthIsAsked (control.is_width_requested),
    .io_status_rxLaneMask (control.receive_lanes),
    .io_status_rxLaneMapCommit (),
    .io_status_remoteClockPhase (control.remote_requests_quarter_rate),
    .io_status_initLinkWidth (),
    .io_status_remoteLinkErrorRequest (control.remote_requested_linkerror),
    .io_status_sideband_sbParityErrSeen (control.had_parity_error),
    .io_status_sideband_sbErrorEvent (control.has_fatal_packet),
    .io_status_sideband_rdiTimeoutEvent (control.sideband_timeout_event),
    .io_status_fatalIsTimeout (control.failed_by_timeout),
    .io_status_sideband_sbRxPriorityQueuesFullSeen (control.has_full_queue),
    .io_status_sideband_sbPacketLostSeen (control.has_cut_packet),
    .io_status_sideband_sbInvalidRouteUpperSeen (control.has_invalid_route_above),
    .io_status_sideband_sbInvalidRouteCurrSeen (),
    .io_status_sideband_sbInvalidRouteLowerSeen (control.has_invalid_route_below),
    .io_status_sideband_sbUnhandledCurrentLayerMsgSeen (
      control.has_unread_message),
    .io_analog_mainband_tx_ready (control.phy_is_local),
    .io_analog_mainband_tx_bits_data_0 (words.transmit_data[0]),
    .io_analog_mainband_tx_bits_data_1 (words.transmit_data[1]),
    .io_analog_mainband_tx_bits_data_2 (words.transmit_data[2]),
    .io_analog_mainband_tx_bits_data_3 (words.transmit_data[3]),
    .io_analog_mainband_tx_bits_data_4 (words.transmit_data[4]),
    .io_analog_mainband_tx_bits_data_5 (words.transmit_data[5]),
    .io_analog_mainband_tx_bits_data_6 (words.transmit_data[6]),
    .io_analog_mainband_tx_bits_data_7 (words.transmit_data[7]),
`ifndef MODULE_X8
    .io_analog_mainband_tx_bits_data_8 (words.transmit_data[8]),
    .io_analog_mainband_tx_bits_data_9 (words.transmit_data[9]),
    .io_analog_mainband_tx_bits_data_10 (words.transmit_data[10]),
    .io_analog_mainband_tx_bits_data_11 (words.transmit_data[11]),
    .io_analog_mainband_tx_bits_data_12 (words.transmit_data[12]),
    .io_analog_mainband_tx_bits_data_13 (words.transmit_data[13]),
    .io_analog_mainband_tx_bits_data_14 (words.transmit_data[14]),
    .io_analog_mainband_tx_bits_data_15 (words.transmit_data[15]),
`endif
    .io_analog_mainband_tx_bits_valid (words.transmit_valid),
    .io_analog_mainband_tx_bits_clkP (words.transmit_clock_p),
    .io_analog_mainband_tx_bits_clkN (words.transmit_clock_n),
    .io_analog_mainband_tx_bits_trk (words.transmit_track),
    .io_analog_mainband_rx_valid (control.phy_is_local),
    .io_analog_mainband_rx_bits_data_0 (words.receive_data[0]),
    .io_analog_mainband_rx_bits_data_1 (words.receive_data[1]),
    .io_analog_mainband_rx_bits_data_2 (words.receive_data[2]),
    .io_analog_mainband_rx_bits_data_3 (words.receive_data[3]),
    .io_analog_mainband_rx_bits_data_4 (words.receive_data[4]),
    .io_analog_mainband_rx_bits_data_5 (words.receive_data[5]),
    .io_analog_mainband_rx_bits_data_6 (words.receive_data[6]),
    .io_analog_mainband_rx_bits_data_7 (words.receive_data[7]),
`ifndef MODULE_X8
    .io_analog_mainband_rx_bits_data_8 (words.receive_data[8]),
    .io_analog_mainband_rx_bits_data_9 (words.receive_data[9]),
    .io_analog_mainband_rx_bits_data_10 (words.receive_data[10]),
    .io_analog_mainband_rx_bits_data_11 (words.receive_data[11]),
    .io_analog_mainband_rx_bits_data_12 (words.receive_data[12]),
    .io_analog_mainband_rx_bits_data_13 (words.receive_data[13]),
    .io_analog_mainband_rx_bits_data_14 (words.receive_data[14]),
    .io_analog_mainband_rx_bits_data_15 (words.receive_data[15]),
`endif
    .io_analog_mainband_rx_bits_valid (words.receive_valid),
    .io_analog_mainband_rx_bits_clkP (words.receive_clock_p),
    .io_analog_mainband_rx_bits_clkN (words.receive_clock_n),
    .io_analog_mainband_rx_bits_trk (words.receive_track),
    .io_analog_sidebandLink_in_bits (from_remote.data),
    .io_analog_sidebandLink_in_fwClock (from_remote.strobe),
    .io_analog_sidebandLink_out_clk (sideband_clock),
    .io_analog_sidebandLink_out_d0 (sideband_first),
    .io_analog_sidebandLink_out_d1 (sideband_second),
    .io_analog_sidebandLink_out_fwClockD0 (sideband_strobe_enable),
    .io_analog_phy_lanes_mbTxDataEn_0 (words.transmit_data_enable[0]),
    .io_analog_phy_lanes_mbTxDataEn_1 (words.transmit_data_enable[1]),
    .io_analog_phy_lanes_mbTxDataEn_2 (words.transmit_data_enable[2]),
    .io_analog_phy_lanes_mbTxDataEn_3 (words.transmit_data_enable[3]),
    .io_analog_phy_lanes_mbTxDataEn_4 (words.transmit_data_enable[4]),
    .io_analog_phy_lanes_mbTxDataEn_5 (words.transmit_data_enable[5]),
    .io_analog_phy_lanes_mbTxDataEn_6 (words.transmit_data_enable[6]),
    .io_analog_phy_lanes_mbTxDataEn_7 (words.transmit_data_enable[7]),
`ifndef MODULE_X8
    .io_analog_phy_lanes_mbTxDataEn_8 (words.transmit_data_enable[8]),
    .io_analog_phy_lanes_mbTxDataEn_9 (words.transmit_data_enable[9]),
    .io_analog_phy_lanes_mbTxDataEn_10 (words.transmit_data_enable[10]),
    .io_analog_phy_lanes_mbTxDataEn_11 (words.transmit_data_enable[11]),
    .io_analog_phy_lanes_mbTxDataEn_12 (words.transmit_data_enable[12]),
    .io_analog_phy_lanes_mbTxDataEn_13 (words.transmit_data_enable[13]),
    .io_analog_phy_lanes_mbTxDataEn_14 (words.transmit_data_enable[14]),
    .io_analog_phy_lanes_mbTxDataEn_15 (words.transmit_data_enable[15]),
`endif
    .io_analog_phy_lanes_mbTxClkEn (words.transmit_clock_enable),
    .io_analog_phy_lanes_mbTxValidEn (words.transmit_valid_enable),
    .io_analog_phy_lanes_mbTxTrackEn (words.transmit_track_enable),
    .io_analog_phy_lanes_mbRxDataEn_0 (words.receive_data_enable[0]),
    .io_analog_phy_lanes_mbRxDataEn_1 (words.receive_data_enable[1]),
    .io_analog_phy_lanes_mbRxDataEn_2 (words.receive_data_enable[2]),
    .io_analog_phy_lanes_mbRxDataEn_3 (words.receive_data_enable[3]),
    .io_analog_phy_lanes_mbRxDataEn_4 (words.receive_data_enable[4]),
    .io_analog_phy_lanes_mbRxDataEn_5 (words.receive_data_enable[5]),
    .io_analog_phy_lanes_mbRxDataEn_6 (words.receive_data_enable[6]),
    .io_analog_phy_lanes_mbRxDataEn_7 (words.receive_data_enable[7]),
`ifndef MODULE_X8
    .io_analog_phy_lanes_mbRxDataEn_8 (words.receive_data_enable[8]),
    .io_analog_phy_lanes_mbRxDataEn_9 (words.receive_data_enable[9]),
    .io_analog_phy_lanes_mbRxDataEn_10 (words.receive_data_enable[10]),
    .io_analog_phy_lanes_mbRxDataEn_11 (words.receive_data_enable[11]),
    .io_analog_phy_lanes_mbRxDataEn_12 (words.receive_data_enable[12]),
    .io_analog_phy_lanes_mbRxDataEn_13 (words.receive_data_enable[13]),
    .io_analog_phy_lanes_mbRxDataEn_14 (words.receive_data_enable[14]),
    .io_analog_phy_lanes_mbRxDataEn_15 (words.receive_data_enable[15]),
`endif
    .io_analog_phy_lanes_mbRxClkEn (words.receive_clock_enable),
    .io_analog_phy_lanes_mbRxValidEn (words.receive_valid_enable),
    .io_analog_phy_lanes_mbRxTrackEn (words.receive_track_enable),
    .io_analog_phy_freqSel (rate_requested),
    .io_analog_phy_freqReq (rate_request),
    .io_analog_phy_doElectricalIdleTx (control.transmitters_idle),
    .io_analog_phy_doElectricalIdleRx (control.receivers_idle),
    .io_analog_phy_txEqEnable (control.has_equalizer),
    .io_analog_phy_rxTermEnable (control.has_termination),
    .io_analog_phy_rxClkFromTxQReq (local_clock_request),
    .io_analog_phy_pllLock (has_lock),
    .io_analog_phy_freqAck (phy_pins.ack),
    .io_analog_phy_rxClkFromTxQAck (phy_pins.switched),
    .io_clkRst_txDivClk (words.transmit_clock),
    .io_clkRst_txDivRst (transmit_reset),
    .io_clkRst_rxDivClk (words.receive_clock),
    .io_clkRst_rxDivRst (receive_reset),
    .io_hwTuner_active (control.tuner_is_active),
    .io_hwTuner_substate (control.tuner_step),
    .io_hwTuner_speed (),
    .io_hwTuner_residencyLeft (control.time_left),
    .io_hwTuner_waitingForJob (control.tuner_waits_for_job),
    .io_hwTuner_jobBusy (control.tuner_job_busy),
    .io_hwTuner_sweepWaiting (),
    .io_hwTuner_job_ready (control.tuner_job_ready),
    .io_hwTuner_job_valid (control.tuner_job_valid),
    .io_hwTuner_job_bits_testKind (control.tuner_job_is_sweep),
    .io_hwTuner_job_bits_clockPhase (control.tuner_job_phase),
    .io_hwTuner_job_bits_substate (control.tuner_job_step),
    .io_hwTuner_finish (control.tuner_finish),
    .io_hwTuner_abort (control.tuner_abort),
    .io_hwTuner_repeat (control.tuner_repeat),
    .io_hwTuner_fail (control.tuner_fail),
    .io_hwTuner_phaseReq_valid (),
    .io_hwTuner_phaseReq_bits (),
    .io_hwTuner_phaseDone (control.tuner_phase_done),
    .io_hwTuner_calPending (),
    .io_hwTuner_calDone (control.tuner_calibration_done),
    .io_hwTuner_txHold (),
    .io_hwTuner_rxHold (),
    .io_hwTuner_ourEdges_left (control.tuner_left_edge),
    .io_hwTuner_ourEdges_right (control.tuner_right_edge),
    .io_hwTuner_remoteEdges_valid
      (control.tuner_sees.has_edges),
    .io_hwTuner_remoteEdges_bits_left
      (control.tuner_sees.left_edge),
    .io_hwTuner_remoteEdges_bits_right
      (control.tuner_sees.right_edge),
    .io_hwTuner_remoteSwing_valid
      (control.tuner_sees.has_swing),
    .io_hwTuner_remoteSwing_bits
      (control.tuner_sees.swing),
    .io_hwTuner_result_ready (1'b1),
    .io_hwTuner_result_valid (control.tuner_result_valid),
`ifdef MODULE_X8
    .io_hwTuner_result_bits_passVec ({control.tuner_result_lanes[19:16],
                                      control.tuner_result_lanes[7:0]}),
`else
    .io_hwTuner_result_bits_passVec (control.tuner_result_lanes),
`endif
    .io_hwTuner_result_bits_aggregatePass (control.tuner_result_passes),
    .io_hwTuner_result_bits_seq (),
    .io_hwTuner_result_bits_isRemote (control.tuner_result_is_remote),
    .io_hwTuner_fifoLevel (),
    .io_hwTuner_refused (control.tuner_refused),
    .io_hwTuner_overflow ()
  );

`ifdef MODULE_X8
  assign control.software_result_lanes[15:8] = '0;
  assign control.tuner_result_lanes[15:8] = '0;
  assign words.transmit_data[15:8] = '0;
  assign words.transmit_data_enable[15:8] = '0;
  assign words.receive_data_enable[15:8] = '0;
`endif

  // No software register can select the other comparison mode
  compares_lanes: assert property (
      @(posedge clocks.clock) disable iff (clocks.reset)
      !control.setup_is_aggregate)
  else $error("expected the design's tests to compare each Lane, actual all together");
endmodule
