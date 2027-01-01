// Adapter with its register block, between a Protocol Layer, a PHY with the
// remote behind it, and software on the register bus
module tb;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import verif_cfg_pkg::*;
  import verif_cfg_pkg::ADAPTER_TIMEOUT;
  import adapter_register_types_pkg::*;
  import link_registers_pkg::*;
  import adapter_registers_test_pkg::*;

  localparam adapter_design_s DESIGN = '{
    timeout: ADAPTER_TIMEOUT, linkerror: LINK_ERROR_MIN,
    pm_watch: PM_NAK_FLOOR, pm_answer: PM_DEADLINE,
    config_credits: CREDITS,
    has_data_clocks: SEPARATE, has_report_pins: 0, has_retimer_pins: 0,
    plays_registers: 0, first_block_base: 0
  };

  // Design stretches the reset, and all modules around it use the stretched
  // one
  wire reset;

  // Protocol Layer and the PHY are reset with the controller, the registers
  // aren't
  wire link_reset;
  logic power_on_reset = 1;

  clock_reset_if clock_reset ();
  assign link_reset = reset || clock_reset.controller_reset;

  // Controller reset is the output of a flop that the chip reset sets
  always @(posedge clock_reset.clock or posedge reset)
    if (reset) clock_reset.controller_reset <= 1;
    else clock_reset.controller_reset <= clock_reset.controller_reset_next;

  fdi_if fdi (
    .clock (clock_reset.clock),
    .reset (link_reset),
    .transmit_clock (clock_reset.transmit_clock),
    .receive_clock (clock_reset.receive_clock)
  );
  rdi_if rdi (
    .clock (clock_reset.clock),
    .reset (link_reset),
    .transmit_clock (clock_reset.transmit_clock),
    .receive_clock (clock_reset.receive_clock)
  );
  assign rdi.phy_data_clock = clock_reset.receive_clock_source;
  assign fdi.phy_data_clock = clock_reset.receive_clock_source;
  assign clock_reset.word_waits = rdi.pl_valid || rdi.pl_error;

  // "Clock gating is not permitted in LinkError state", nor in Active or in a
  // stall. In other states a PHY may pause it, as for a new rate or phase
  assign clock_reset.transmit_is_needed =
      layer_types_pkg::is_active(rdi.pl_state_sts) ||
      rdi.pl_state_sts === layer_types_pkg::StatusLinkError ||
      rdi.pl_stallreq || rdi.lp_stallack;

  // Models the Protocol Layer, which reports pl_error to the registers on the
  // control clock. One report may stand for more than one error
  bit [31:0] errors_seen = 0;
  bit [31:0] errors_told = 0;
  logic error_report = 0;
  always @(posedge clock_reset.receive_clock)
    if (!link_reset && fdi.pl_error === 1) errors_seen <= errors_seen + 1;
  always @(posedge clock_reset.clock) begin
    error_report <= errors_seen != errors_told;
    errors_told <= errors_seen;
  end

  adapter_register_if registers (
    .clock (clock_reset.clock),
    .reset (reset)
  );
  register_bus_if bus (
    .clock (clock_reset.clock),
    .reset (reset)
  );

  phy_fault_if phy_faults (
    .clock (clock_reset.clock),
    .reset (link_reset)
  );

  phy_parameter_if phy_parameters (
    .clock (clock_reset.clock)
  );

  // With a planted fault, a pulse as from an edge that the reset itself creates
  always @(posedge clock_reset.controller_reset)
    if (phy_faults.logs_error_at_reset && !reset) begin
      force dut._bridge_io_regs_adapterToRegs_uncorrErrSet_2 = 1;
      @(posedge clock_reset.clock);
      #1ps release dut._bridge_io_regs_adapterToRegs_uncorrErrSet_2;
    end

  initial begin
    @(negedge clock_reset.reset);
    power_on_reset = 0;
  end

  phy_setting_if phy_settings (.clock (clock_reset.clock));

  // PHY has more bits of the threshold than the register
  logic [15:0] lane_threshold;
  assign phy_settings.speed = rdi.pl_speedmode;
  assign phy_settings.terminated_driven.of_this_die =
      training_states.is_terminated;
  assign phy_settings.given_driven[SettingWordTargetWidth][31:5] = '0;
  assign phy_settings.given_driven[SettingWordTargetWidth][1:0] = '0;
  assign phy_settings.given_driven[SettingWordEqualizer] =
      32'(training_states.is_equalized) << STATUS_EQUALIZER;
  assign phy_settings.given_driven[SettingWordInitialization][31:3] = '0;
  assign phy_settings.given_driven[SettingWordPattern][31:27] = '0;
  assign phy_settings.given_driven[SettingWordLaneMask][31:verif_cfg_pkg::N_LANES] = '0;
  assign phy_settings.given_driven[SettingWordThreshold][15:0] =
      {lane_threshold[11:0], lane_threshold[15:12]};
  assign phy_settings.given_driven[SettingWordReport][15:0] = '0;
  assign phy_settings.given_driven[SettingWordReport][17] = '0;
  assign phy_settings.given_driven[SettingWordReport][19] = '0;
  assign phy_settings.given_driven[SettingWordReport][31:21] = '0;
  assign phy_settings.given_driven[SettingWordRepair][1:0] = '0;
  assign phy_settings.given_driven[SettingWordRepair][6:3] = '0;
  assign phy_settings.given_driven[SettingWordRepair][31:15] = '0;

  phy_report_if phy_reports (
    .clock (clock_reset.clock),
    .reset (reset)
  );

  interrupt_if interrupts (
    .clock (clock_reset.clock)
  );

  training_state_if training_states (
    .clock (clock_reset.clock),
    .reset (link_reset)
  );

  assign training_states.speed = '{mode: rdi.pl_speedmode,
                                   maximum: rdi.pl_max_speedmode,
                                   width: rdi.pl_lnk_cfg};

  training_state_model training (
    .clock (clock_reset.clock),
    .reset (link_reset),
    .rdi_state (rdi.pl_state_sts),
    .is_recentering (rdi.pl_phyinrecenter),
    .is_present (rdi.pl_inband_pres),
    .width (rdi.pl_lnk_cfg),
    .gives_up (training_states.gives_up),
    .holds_state (training_states.holds_state),
    .held_state (training_states.held_state),
    .request_has_changed (training_states.change_driven),
    .linkspeed (training_states.linkspeed),
    .request_is_tried (training_states.link_test_is_done),
    .retrain_entry (training_states.retrain_entry),
    .register_is_written (bus.a_valid && bus.a_ready &&
                          bus.a.opcode != register_bus_types_pkg::RequestOpcodeRead),
    .remote_shows_both (training_states.remote_shows_both),
    .first_width (training_states.first_width),
    .report (training_states.report),
    .has_parameters (training_states.has_parameters),
    .unshown (training_states.unshown),
    .detailed_state (training_states.detailed_state),
    .main_state (training_states.state)
  );

  // Raw Format on a die without Retimer or Retry doesn't use these
  assign fdi.pl_retimer_crd = 0;
  assign fdi.pl_dllp_valid = 0;
  assign fdi.pl_flit_cancel = 0;
  assign rdi.lp_retimer_crd = 0;

  // Reports end in the register block, which software reads
  assign registers.reports = '0;

  // The Protocol Layer reports an error only while the registers allow it, and
  // it also reports a bad word as a correctable one
  wire reports_correctable = (fdi.pl_cerror || error_report) &&
                             phy_settings.given[SettingWordReport][16];
  assign phy_settings.reports_correctable = reports_correctable;
  wire reports_nonfatal = fdi.pl_nferror && phy_settings.given[SettingWordReport][18];
  wire reports_fatal = fdi.pl_trainerror && phy_settings.given[SettingWordReport][20];

  // Protocol Layer forwards these at once or a clock later, so the
  // registers can't rely on equality with the pins. A reset of the controller
  // takes all layers down in one clock, so no value remains for later
  typedef struct packed {
    logic [3:0] state;
    logic       has_protocol;
    logic [3:0] protocol;
    logic [3:0] flit_format;
    logic       is_stalled;
    logic       is_recentering;
    logic       is_in_l1;
    logic       is_in_l2;
    logic [2:0] speed;
    logic       maximum_speed;
    logic [2:0] width;
  } protocol_status_s;
  protocol_status_s shown, shown_before, told;
  bit tells_late;

  // Injected fault, in which this layer and the PHY go down a clock after
  // the Adapter
  bit goes_down_late;
  initial begin
    tells_late = $urandom_range(1);
    goes_down_late = 0;
    if ($test$plusargs("error=tells_status_into_reset")) begin
      tells_late = 1;
      goes_down_late = !$test$plusargs("no_fault");
    end

    // PHY of the controller loses the state of RDI in the first clock of a
    // reset, not one later (assert_controller_reset_rdi_in_reset)
    rdi.phy_shares_reset = !goes_down_late;
    `uvm_info("late_status", $sformatf("the Protocol Layer's status comes %s",
                                       tells_late ? "a clock later"
                                                  : "at once"), UVM_LOW)
  end
  assign shown = '{
    state: fdi.pl_state_sts,
    has_protocol: fdi.pl_protocol_vld,
    protocol: fdi.pl_protocol,
    flit_format: fdi.pl_protocol_flitfmt,
    is_stalled: fdi.lp_stallack,
    is_recentering: fdi.pl_phyinrecenter,
    is_in_l1: fdi.pl_phyinl1,
    is_in_l2: fdi.pl_phyinl2,
    speed: fdi.pl_speedmode,
    maximum_speed: fdi.pl_max_speedmode,
    width: fdi.pl_lnk_cfg
  };
  always @(posedge clock_reset.clock)
    if (link_reset || clock_reset.controller_reset_next && !goes_down_late)
      shown_before <= '0;
    else shown_before <= shown;
  assign told = tells_late ? shown_before : shown;

  D2DAdapterRegsView dut (
    .clk (clock_reset.clock),
    .rst (power_on_reset),
    .chip_rst (clock_reset.reset),
    .tx_clk (clock_reset.transmit_clock),
    .rx_clk (clock_reset.receive_clock),
    .dom_rst (reset),
    .controller_rst_next (clock_reset.controller_reset_next),
    .tx_rst (),
    .rx_rst (),
    .bus_a_ready (bus.a_ready),
    .bus_a_valid (bus.a_valid),
    .bus_a_bits_opcode (bus.a.opcode),
    .bus_a_bits_param (bus.a.param),
    .bus_a_bits_size (bus.a.size),
    .bus_a_bits_source (bus.a.source),
    .bus_a_bits_address (bus.a.address),
    .bus_a_bits_mask (bus.a.mask),
    .bus_a_bits_data (bus.a.data),
    .bus_a_bits_corrupt (bus.a.corrupt),
    .bus_d_ready (bus.d_ready),
    .bus_d_valid (bus.d_valid),
    .bus_d_bits_opcode (bus.d.opcode),
    .bus_d_bits_param (bus.d.param),
    .bus_d_bits_size (bus.d.size),
    .bus_d_bits_source (bus.d.source),
    .bus_d_bits_sink (bus.d.sink),
    .bus_d_bits_denied (bus.d.denied),
    .bus_d_bits_data (bus.d.data),
    .bus_d_bits_corrupt (bus.d.corrupt),
    .irq_0 (interrupts.driven[0]),
    .irq_1 (interrupts.driven[1]),
    .irq_2 (interrupts.driven[2]),
    .irq_3 (interrupts.driven[3]),
    .ctrl_linkReset (registers.settings.link_reset),
    .ctrl_pwrGood (phy_settings.chosen_by_chip[11]),
    .ctrl_retryTrainingAmt (phy_settings.chosen_by_chip[10:1]),
    .ctrl_repairClkBypass (phy_settings.chosen_by_chip[0]),
    .chip_rxOverflow (1'b0),
    .phy_ctrl_pwrGood (phy_settings.choice_driven[11]),
    .phy_ctrl_retryTrainingAmt (phy_settings.choice_driven[10:1]),
    .phy_ctrl_repairClkBypass (phy_settings.choice_driven[0]),
    .phy_ctrl_localPhyParamSettings_valid (phy_parameters.valid),
    .phy_ctrl_localPhyParamSettings_bits_voltageSwing (
        phy_parameters.driven.voltage_swing),
    .phy_ctrl_localPhyParamSettings_bits_maxDataRate (
        phy_parameters.driven.data_rate),
    .phy_ctrl_localPhyParamSettings_bits_clockMode (
        phy_parameters.driven.clock_mode),
    .phy_ctrl_localPhyParamSettings_bits_clockPhase (
        phy_parameters.driven.clock_phase),
    .phy_ctrl_localPhyParamSettings_bits_ucieSx8 (
        phy_parameters.driven.is_half_module),
    .phy_ctrl_localPhyParamSettings_bits_sbFeatExt (
        phy_parameters.driven.has_sideband_features),
    .phy_ctrl_localPhyParamSettings_bits_txAdjRuntime (
        phy_parameters.driven.recalibration),
    .phy_ctrl_localPhyParamSettings_bits_moduleId (
        phy_parameters.driven.module_number),
    .phy_ctrl_linkTrainingParameters_clockPhase (
        phy_settings.given_driven[SettingWordPattern][9:6]),
    .phy_ctrl_linkTrainingParameters_dataPattern (
        phy_settings.given_driven[SettingWordPattern][2:0]),
    .phy_ctrl_linkTrainingParameters_validPattern (
        phy_settings.given_driven[SettingWordPattern][5:3]),
    .phy_ctrl_linkTrainingParameters_patternMode (
        phy_settings.given_driven[SettingWordPattern][10]),
    .phy_ctrl_linkTrainingParameters_iterationCount (
        phy_settings.given_driven[SettingWordCount][31:16]),
    .phy_ctrl_linkTrainingParameters_idleCount (
        phy_settings.given_driven[SettingWordCount][15:0]),
    .phy_ctrl_linkTrainingParameters_burstCount (
        phy_settings.given_driven[SettingWordPattern][26:11]),
    .phy_ctrl_linkTrainingParameters_maxErrorThreshold (
        phy_settings.given_driven[SettingWordThreshold][31:16]),
    .phy_ctrl_linkTrainingParameters_comparisonMode (
        phy_settings.compares_all_lanes_driven),
    .phy_ctrl_swStartLinkTraining (training_states.start_request),
    .phy_ctrl_remoteLinkErrorLogged (
        training_states.remote_error_is_logged),
    .phy_ctrl_phyInitControl (
        phy_settings.given_driven[SettingWordInitialization][2:0]),
    .phy_ctrl_resumeTrainingPending (phy_settings.resume_driven),
    .phy_ctrl_trainingPaused (phy_settings.is_paused),
    .phy_ctrl_resumeTrainingDone (phy_settings.resume_done),
    .phy_ctrl_linkOpParamOverride (phy_reports.choices.tests_follow_setup),
    .phy_ctrl_maxErrorThresholdPerLane (lane_threshold),
    .phy_ctrl_rxCompareLaneMask (
        phy_settings.given_driven[SettingWordLaneMask][verif_cfg_pkg::N_LANES-1:0]),
    .phy_ctrl_remoteRxTerminated (phy_settings.terminated_driven.of_remote),
    .phy_ctrl_remoteRxPostambleWords (phy_reports.choices.postamble_words),
    .phy_ctrl_txClkParkLow (phy_reports.choices.clock_parks_low),
    .phy_ctrl_txWordsInPhy (phy_reports.choices.tx_words),
    .phy_ctrl_rxWordsInPhy (phy_reports.choices.rx_words),
    .phy_ctrl_targetWidthCode (
        phy_settings.given_driven[SettingWordTargetWidth][4:2]),
    .phy_ctrl_txEqEnable (training_states.is_equalized),
    .phy_ctrl_rxTermEnable (training_states.is_terminated),
    .phy_ctrl_changeInRuntimeLinkCtrlRegsDetected (
        training_states.change_driven),
    .phy_ctrl_runtimeLinkCtrlBusyBit (training_states.busy_driven),
    .phy_ctrl_runtimeRequestForRepair (
        phy_settings.given_driven[SettingWordRepair][2]),
    .phy_ctrl_runtimeLaneRepairId (
        phy_settings.given_driven[SettingWordRepair][14:8]),
    .phy_ctrl_injectStuckAt (phy_settings.given_driven[SettingWordRepair][7]),
    .phy_ctrl_trainerCtrl_swJobsEn (phy_reports.choices.software_gives_jobs),
    .phy_ctrl_trainerCtrl_hwFullRate (
        phy_reports.choices.hardware_uses_full_rate),
    .phy_ctrl_trainerCtrl_autoFinishEn (phy_reports.choices.finishes_by_itself),
    .phy_ctrl_trainerCtrl_finishWatermark (
        phy_reports.choices.finish_watermark),
    .phy_ctrl_trainerCtrl_timeoutCycles (phy_reports.choices.train_clocks),
    .phy_ctrl_trainerCtrl_job_valid (phy_reports.job_offered),
    .phy_ctrl_trainerCtrl_job_bits_testKind (phy_reports.choices.job[0]),
    .phy_ctrl_trainerCtrl_job_bits_clockPhase (phy_reports.choices.job[2:1]),
    .phy_ctrl_trainerCtrl_job_bits_substate (phy_reports.choices.job[7:3]),
    .phy_ctrl_trainerCtrl_finish (phy_reports.commands.train_finish),
    .phy_ctrl_trainerCtrl_abort (phy_reports.commands.train_abort),
    .phy_ctrl_trainerCtrl_repeat (phy_reports.commands.train_repeat),
    .phy_ctrl_trainerCtrl_fail (phy_reports.commands.train_fail),
    .phy_ctrl_trainerCtrl_phaseDone (phy_reports.commands.train_phase_done),
    .phy_ctrl_trainerCtrl_fifoPop (phy_reports.commands.train_pop),
    .phy_ctrl_trainerCtrl_swCalDone (phy_reports.commands.calibration_done),
    .phy_ctrl_trainerCtrl_ourEdges_left (phy_reports.choices.edges[7:0]),
    .phy_ctrl_trainerCtrl_ourEdges_right (phy_reports.choices.edges[15:8]),
    .phy_ctrl_trainerStatus_jobTaken (phy_reports.job_taken),
    .phy_ctrl_trainerStatus_jobBusy (phy_reports.shown[ShownWordTrainStatus][0]),
    .phy_ctrl_trainerStatus_swActive (phy_reports.shown[ShownWordTrainStatus][15]),
    .phy_ctrl_trainerStatus_waitingForJob (phy_reports.shown[ShownWordTrainStatus][1]),
    .phy_ctrl_trainerStatus_sweepWaiting (phy_reports.shown[ShownWordTrainStatus][21]),
    .phy_ctrl_trainerStatus_phaseReq_valid (
        phy_reports.shown[ShownWordTrainStatus][18]),
    .phy_ctrl_trainerStatus_phaseReq_bits (
        phy_reports.shown[ShownWordTrainStatus][20:19]),
    .phy_ctrl_trainerStatus_txHold (phy_reports.shown[ShownWordTrainStatus][16]),
    .phy_ctrl_trainerStatus_rxHold (phy_reports.shown[ShownWordTrainStatus][17]),
    .phy_ctrl_trainerStatus_refused (phy_reports.refuses),
    .phy_ctrl_trainerStatus_overflow (phy_reports.loses_result),
    .phy_ctrl_trainerStatus_calPending (
        phy_reports.shown[ShownWordCalibrationStatus][0]),
    .phy_ctrl_trainerStatus_fifoLevel (phy_reports.shown[ShownWordTrainStatus][9:6]),
    .phy_ctrl_trainerStatus_substate (phy_reports.shown[ShownWordTrainStatus][14:10]),
    .phy_ctrl_trainerStatus_residencyLeft (phy_reports.shown[ShownWordTimeLeft][23:0]),
    .phy_ctrl_trainerStatus_remoteEdges_valid (
        phy_reports.shown[ShownWordPartnerEye][16]),
    .phy_ctrl_trainerStatus_remoteEdges_bits_left (
        phy_reports.shown[ShownWordPartnerEye][7:0]),
    .phy_ctrl_trainerStatus_remoteEdges_bits_right (
        phy_reports.shown[ShownWordPartnerEye][15:8]),
    .phy_ctrl_trainerStatus_remoteSwing_valid (
        phy_reports.shown[ShownWordPartnerParameters][7]),
    .phy_ctrl_trainerStatus_remoteSwing_bits (
        phy_reports.shown[ShownWordPartnerParameters][4:0]),
    .phy_ctrl_trainerStatus_result_valid (phy_reports.shown[ShownWordResultHigh][16]),
    .phy_ctrl_trainerStatus_result_bits_passVec (
        phy_reports.shown[ShownWordResultLow][RESULT_PASS_WIDTH-1:0]),
    .phy_ctrl_trainerStatus_result_bits_aggregatePass (
        phy_reports.shown[ShownWordResultHigh][13]),
    .phy_ctrl_trainerStatus_result_bits_seq (
        phy_reports.shown[ShownWordResultLow][31:28]),
    .phy_ctrl_trainerStatus_result_bits_isRemote (
        phy_reports.shown[ShownWordResultHigh][14]),
    .phy_ctrl_rxRecalCtrl_enable (phy_reports.choices.may_recalibrate),
    .phy_ctrl_rxRecalCtrl_start (phy_reports.commands.recalibration_start),
    .phy_ctrl_rxRecalCtrl_adjust_valid (
        phy_reports.commands.recalibration_adjust),
    .phy_ctrl_rxRecalCtrl_adjust_bits (phy_reports.choices.adjustment),
    .phy_ctrl_rxRecalCtrl_finish (phy_reports.commands.recalibration_finish),
    .phy_ctrl_rxRecalStatus_busy (phy_reports.shown[ShownWordRecalibrationStatus][0]),
    .phy_ctrl_rxRecalStatus_tracking (
        phy_reports.shown[ShownWordRecalibrationStatus][1]),
    .phy_ctrl_rxRecalStatus_adjustPending (
        phy_reports.shown[ShownWordRecalibrationStatus][2]),
    .phy_ctrl_rxRecalStatus_lastStatus (
        phy_reports.shown[ShownWordRecalibrationStatus][4:3]),
    .phy_ctrl_rxRecalStatus_timedOut (
        phy_reports.shown[ShownWordRecalibrationStatus][5]),
    .phy_ctrl_timers_handshakeTimeout (phy_reports.choices.handshake_clocks),
    .phy_ctrl_timers_resetMin (phy_reports.choices.reset_clocks),
    .phy_ctrl_timers_linkErrorMin (phy_reports.choices.linkerror_clocks),
    .phy_status_ltState (training_states.state),
    .phy_status_currentState (training_states.detailed_state),
    .phy_status_trainingTimedout (training_states.state_has_timed_out),
    .phy_status_clearRuntimeLinkCtrlBusyBit (
        training_states.link_test_is_done),
    .phy_status_fatalTrainingError (training_states.training_is_fatal),
    .phy_status_fatalIsTimeout (training_states.timeout_is_fatal),
    .phy_status_negotiatedPhyParamSettings_valid (
        training_states.has_parameters),
    .phy_status_negotiatedPhyParamSettings_bits_voltageSwing (
        training_states.unshown.voltage_swing),
    .phy_status_negotiatedPhyParamSettings_bits_maxDataRate (
        training_states.unshown.data_rate),
    .phy_status_negotiatedPhyParamSettings_bits_clockMode (
        training_states.report.remote_is_free_running),
    .phy_status_negotiatedPhyParamSettings_bits_clockPhase (
        training_states.unshown.clock_phase),
    .phy_status_negotiatedPhyParamSettings_bits_ucieSx8 (
        training_states.unshown.is_half_module),
    .phy_status_negotiatedPhyParamSettings_bits_sbFeatExt (
        training_states.unshown.has_sideband_features),
    .phy_status_negotiatedPhyParamSettings_bits_txAdjRuntime (
        training_states.report.recalibration),
    .phy_status_negotiatedPhyParamSettings_bits_moduleId (
        training_states.unshown.module_number),
    .phy_status_linkWidth (rdi.pl_lnk_cfg),
    .phy_status_freqSel (4'(rdi.pl_speedmode)),
    .phy_status_doLaneReversal (training_states.report.is_reversed),
    .phy_status_widthDegraded (training_states.report.is_degraded),
    .phy_status_rxLaneMask (phy_settings.lanes_found),
    .phy_status_rxLaneMapCommit (phy_settings.lanes_change),
    .phy_status_remoteClockPhase (
        training_states.report.remote_wants_quadrature),
    .phy_status_initLinkWidth (training_states.first_width),
    .phy_status_widthIsAsked (training_states.shown_as_asked),
    .phy_status_remoteLinkErrorRequest (
        training_states.remote_wants_error),
    .phy_status_sideband_sbParityErrSeen (phy_faults.seen[SidebandFaultWrongParity]),
    .phy_status_sideband_sbErrorEvent (
        training_states.sideband_has_fault),
    .phy_status_sideband_sbRxPriorityQueuesFullSeen (
        phy_faults.seen[SidebandFaultReceiveQueueFull]),
    .phy_status_sideband_sbPacketLostSeen (
        phy_faults.seen[SidebandFaultRestOfPacketLost]),
    .phy_status_sideband_rdiTimeoutEvent (
        training_states.handshake_times_out),
    .phy_status_sideband_sbInvalidRouteUpperSeen (
        phy_faults.seen[SidebandFaultRouteFromAdapter]),
    .phy_status_sideband_sbInvalidRouteCurrSeen (
        phy_faults.seen[SidebandFaultRouteFromPhy]),
    .phy_status_sideband_sbInvalidRouteLowerSeen (
        phy_faults.seen[SidebandFaultRouteFromRemote]),
    .phy_status_sideband_sbUnhandledCurrentLayerMsgSeen (
        phy_faults.seen[SidebandFaultUnhandledMessage]),
    .proto_ctrl_requestActive (training_states.wants_active),
    .proto_ctrl_requestRetrain (training_states.wants_retrain),
    .proto_ctrl_requestLinkReset (phy_reports.choices.wants_linkreset),
    .proto_ctrl_requestDisable (phy_reports.choices.wants_disabled),
    .proto_ctrl_requestLinkError (phy_reports.choices.wants_linkerror),
    .proto_ctrl_corrProtoReport (phy_settings.given_driven[SettingWordReport][16]),
    .proto_ctrl_nonFatalProtoReport (
        phy_settings.given_driven[SettingWordReport][18]),
    .proto_ctrl_fatalProtoReport (phy_settings.given_driven[SettingWordReport][20]),
    .proto_status_linkState (told.state),
    .proto_status_negotiatedProtocolValid (told.has_protocol),
    .proto_status_negotiatedProtocol (told.protocol),
    .proto_status_negotiatedFlitFormat (told.flit_format),
    .proto_status_stalled (told.is_stalled),
    .proto_status_phyInRecenter (told.is_recentering),
    .proto_status_phyInL1 (told.is_in_l1),
    .proto_status_phyInL2 (told.is_in_l2),
    .proto_status_speedmode (told.speed),
    .proto_status_maxSpeedmode (told.maximum_speed),
    .proto_status_lnkCfg (told.width),
    .proto_status_errCorrectable (reports_correctable),
    .proto_status_errUncorrectable (error_report),
    .proto_status_fdiNonFatalError (reports_nonfatal),
    .proto_status_fdiFatalError (reports_fatal),
`include "adapter_interface_connections.svh"
  );

  // Bus of the agents is as wide as the widest one of the spec
  if (verif_cfg_pkg::NC < layer_types_pkg::CONFIG_WIDTH_MAX)
  begin : gen_unused_config_pins
    assign fdi.pl_cfg[layer_types_pkg::CONFIG_WIDTH_MAX-1:
                      verif_cfg_pkg::NC] = '0;
    assign rdi.lp_cfg[layer_types_pkg::CONFIG_WIDTH_MAX-1:
                      verif_cfg_pkg::NC] = '0;
  end

  initial begin
    test_common_pkg::set_time_format();
    uvm_config_db #(virtual fdi_if)::set(null, "uvm_test_top.*", "vif", fdi);
    uvm_config_db #(virtual rdi_if)::set(null, "uvm_test_top.*", "vif", rdi);
    uvm_config_db #(virtual adapter_register_if)::set(
        null, "uvm_test_top.*", "vif", registers);
    uvm_config_db #(virtual register_bus_if)::set(
        null, "uvm_test_top.*", "vif", bus);
    uvm_config_db #(virtual phy_fault_if)::set(
        null, "uvm_test_top*", "phy_faults", phy_faults);
    uvm_config_db #(virtual phy_setting_if)::set(
        null, "*", "phy_settings", phy_settings);
    uvm_config_db #(virtual phy_report_if)::set(
        null, "*", "phy_reports", phy_reports);
    uvm_config_db #(virtual interrupt_if)::set(
        null, "*", "interrupts", interrupts);
    uvm_config_db #(virtual training_state_if)::set(
        null, "*", "training_states", training_states);
    uvm_config_db #(virtual phy_parameter_if)::set(
        null, "uvm_test_top*", "phy_parameters", phy_parameters);
    uvm_config_db #(virtual clock_reset_if)::set(
        null, "uvm_test_top", "clock_reset_vif", clock_reset);
    uvm_config_db #(adapter_design_s)::set(
        null, "uvm_test_top*", "design", DESIGN);
    use_software_on_the_bus();
    run_test();
  end
endmodule
