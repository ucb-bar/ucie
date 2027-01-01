// Gives one of the checkers a wrong observation, to show that its rule detects
// it. +error=NAME selects the fault, +expect=ID the rule that it breaks, and
// +log=RULE a bit that is to be hidden
class register_error_test extends register_status_test;
  `uvm_component_utils(register_error_test)

  local register_fault fault;

  localparam int unsigned ROUNDS_MOST = 12;

  // Last round has to end before the time limit of the run. A fault without
  // its case is then reported as one that the checker had no chance to detect
  localparam realtime LAST_START = TIME_LIMIT / 2;

  localparam int unsigned SILENT_PERCENT = 50;
  localparam int unsigned POISON_PERCENT = 60;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    string name;
    fault = register_fault::type_id::create("fault");
    void'($value$plusargs("error=%s", name));
    if (!enum_from_id #(register_fault_e)::find(name, fault.kind))
      `uvm_fatal("error_name", {"unknown +error=", name})
    if ($value$plusargs("log=%s", name) &&
        !enum_from_id #(link_status_rule_e)::find(name, fault.hidden))
      `uvm_fatal("error_name", {"unknown +log=", name})
    uvm_config_db #(register_fault)::set(this, "env.*", "fault", fault);
    super.build_phase(phase);
    if (floods()) tolerate_flood();
    if (!leaves_fault_out) replace_checkers();
  endfunction

  local function void replace_checkers();
    register_value_checker::type_id::set_type_override(
        faulty_value_checker::get_type());
    link_status_checker::type_id::set_type_override(
        faulty_status_checker::get_type());
    error_signal_checker::type_id::set_type_override(
        faulty_signal_checker::get_type());
    link_test_checker::type_id::set_type_override(
        faulty_link_test_checker::get_type());
    phy_log_checker::type_id::set_type_override(
        faulty_phy_log_checker::get_type());
    link_condition_checker::type_id::set_type_override(
        faulty_condition_checker::get_type());
    training_start_checker::type_id::set_type_override(
        faulty_start_checker::get_type());
    phy_setting_checker::type_id::set_type_override(
        faulty_setting_checker::get_type());
    trainer_flag_checker::type_id::set_type_override(
        faulty_flag_checker::get_type());
    receiver_overflow_checker::type_id::set_type_override(
        faulty_overflow_checker::get_type());
    interrupt_checker::type_id::set_type_override(
        faulty_interrupt_checker::get_type());
    vendor_register_checker::type_id::set_type_override(
        faulty_vendor_checker::get_type());
    register_answer_checker::type_id::set_type_override(
        faulty_answer_checker::get_type());
    capability_log_checker::type_id::set_type_override(
        faulty_capability_checker::get_type());
    mailbox_checker::type_id::set_type_override(
        faulty_reset_checker::get_type());
    link_hierarchy_checker::type_id::set_type_override(
        faulty_retrain_checker::get_type());
    if (fault.kind == RegisterFaultSilentInReset)
      register_access_scoreboard::type_id::set_type_override(
          silent_access_scoreboard::get_type());
  endfunction

  local function bit floods();
    return fault.kind inside {RegisterFaultKeepsLinkAfterOverflow, RegisterFaultHidesOverflowSignal,
                              RegisterFaultChangesOverflowKind,
                              RegisterFaultKeepsOldOverflowKind} ||
           fault.kind == RegisterFaultHidesLog && fault.hidden == LinkStatusOverflowLogged;
  endfunction

  local function void tolerate_flood();
    expected_error_catcher flood_errors =
        expected_error_catcher::type_id::create("flood_errors");
    flood_errors.tolerated_ids = config_flood_sequence::SIDE_EFFECTS;
    uvm_report_cb::add(null, flood_errors);
  endfunction

  protected virtual function bit has_training_accesses();
    return !changes_defaults() &&
           fault.kind != RegisterFaultSendsCanceledRequest &&
           !(fault.kind inside {RegisterFaultLogsOpenWaitTwice, RegisterFaultKeepsOldReason});
  endfunction

  // Each round of a canceled request takes the whole time of an access
  protected virtual function int unsigned slow_percent();
    if (fault.kind == RegisterFaultSendsCanceledRequest) return 0;
    return super.slow_percent();
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    if (fault.kind == RegisterFaultSendsCanceledRequest)
      env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  local function bit changes_defaults();
    return fault.kind inside {RegisterFaultLowersDefaultSpeed, RegisterFaultChangesDefaultFormat,
                              RegisterFaultFreezesTarget, RegisterFaultChangesWrittenTarget};
  endfunction

  // Reset can only end an access that has no answer yet
  protected virtual function void configure();
    super.configure();
    cfg.m_fdi_agent_cfg.error_injection_enabled |= floods();
    cfg.m_rdi_agent_cfg.error_injection_enabled |= floods();

    // Any request with the tag of an answer has to fit it
    if (floods()) begin
      cfg.m_fdi_agent_cfg.sends_reserved_bits = 0;
      cfg.m_rdi_agent_cfg.sends_reserved_bits = 0;
    end
    if (fault.kind == RegisterFaultSucceedsAfterReset)
      cfg.m_remote_agent_cfg.silent_percent = SILENT_PERCENT;
    if (fault.kind == RegisterFaultShowsPoisonedData)
      cfg.m_remote_agent_cfg.poison_percent = POISON_PERCENT;

    // PHY needs the clock in Reset, and a request for it takes too long
    if (fault.kind == RegisterFaultLosesErrorAtExit) cfg.m_rdi_agent_cfg.holds_clock_request = 1;
  endfunction

  // Some of the bits need an event that is rare otherwise
  protected virtual function events_e pick_events();
    if (fault.kind == RegisterFaultShowsFailedExchange ||
        fault.kind == RegisterFaultHidesLog && fault.hidden == LinkStatusInvalidExchangeLogged)
      return EventsFailedExchange;
    if (fault.kind == RegisterFaultHidesLog && fault.hidden == LinkStatusTimeoutLogged ||
        fault.kind inside {RegisterFaultChangesReason, RegisterFaultNamesSecondStack})
      return EventsMissingAnswer;
    return EventsAnyTraffic;
  endfunction

  virtual task run_stimulus();
    start_remote();
    repeat (ROUNDS_MOST)
      if (!was_injected() && $realtime < LAST_START) run_sequence();
  endtask

  protected virtual function bit was_injected();
    return fault.moments != 0;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_held_access_sequence held;
    register_severity_race_sequence race;
    register_two_writers_sequence writers;
    register_held_reset_sequence reset;
    register_first_fatal_sequence fatal;
    register_exit_error_sequence ends;
    register_part_capability_sequence part;
    register_link_capability_sequence capability;
    register_link_test_sequence repair;
    register_vendor_sequence vendor;
    register_interrupt_sequence interrupts;
    register_dead_remote_sequence dead;
    register_link_change_sequence change;
    register_timed_exit_sequence timed_exit;
    register_cut_retrain_sequence cut;
    register_slow_retrain_sequence slow;
    register_overflow_sequence overflow;
    register_cut_exchange_sequence exchange;
    register_given_up_exchange_sequence given_up;
    register_canceled_request_sequence canceled;
    if (floods()) begin
      overflow = register_overflow_sequence::type_id::create("stimulus");
      overflow.clock_reset_vif = clock_reset_vif;
      overflow.always_changes = fault.kind == RegisterFaultKeepsOldOverflowKind;
      return overflow;
    end
    case (fault.kind)
      RegisterFaultHidesExchangeAfterRetrain: begin
        exchange = register_cut_exchange_sequence::type_id::create("stimulus");
        exchange.clock_reset_vif = clock_reset_vif;
        return exchange;
      end
      RegisterFaultCountsLateAdvertisement: begin
        given_up =
            register_given_up_exchange_sequence::type_id::create("stimulus");
        given_up.clock_reset_vif = clock_reset_vif;
        given_up.exchange = env.exchange_checker;
        return given_up;
      end
      RegisterFaultSendsCanceledRequest: begin
        canceled = register_canceled_request_sequence::type_id::create("stimulus");
        canceled.clock_reset_vif = clock_reset_vif;
        canceled.timeout_cycles = timeout_cycles;
        return canceled;
      end
      RegisterFaultSucceedsAfterReset, RegisterFaultRepeatsRetrain,
      RegisterFaultLogsErrorAtReset:
        return create_controller_reset_sequence();
      RegisterFaultTakesWriteInReset, RegisterFaultLosesStickyWrite,
      RegisterFaultSilentInReset: begin
        reset = register_held_reset_sequence::type_id::create("stimulus");
        reset.clock_reset_vif = clock_reset_vif;
        reset.timeout_cycles = timeout_cycles;
        return reset;
      end
      RegisterFaultAnswersAfterLinkReset, RegisterFaultSucceedsAfterLinkReset: begin
        held = register_held_access_sequence::type_id::create("stimulus");
        held.clock_reset_vif = clock_reset_vif;
        held.timeout_cycles = timeout_cycles;
        return held;
      end
      RegisterFaultKeepsFatalSignal, RegisterFaultLosesFatalAtExit,
      RegisterFaultLosesFatalAfterExit,
      RegisterFaultLosesErrorAtExit: begin
        ends = register_exit_error_sequence::type_id::create("stimulus");
        ends.clock_reset_vif = clock_reset_vif;
        ends.reports_at_end = fault.kind != RegisterFaultKeepsFatalSignal;
        ends.starts_with_pin = 1;
        ends.meets_exit = fault.kind == RegisterFaultLosesErrorAtExit;
        return ends;
      end
      RegisterFaultHidesBandwidthChange, RegisterFaultHidesChangeInRetrain,
      RegisterFaultHidesEndOfWorseLink, RegisterFaultInventsBandwidthChange: begin
        change = register_link_change_sequence::type_id::create("stimulus");
        change.clock_reset_vif = clock_reset_vif;
        change.only_leaves = fault.kind == RegisterFaultHidesEndOfWorseLink;
        return change;
      end
      RegisterFaultHidesChangeAtOnce, RegisterFaultHidesChangeAfter1,
      RegisterFaultHidesChangeAfter2, RegisterFaultHidesChangeAfter3: begin
        timed_exit = register_timed_exit_sequence::type_id::create("stimulus");
        timed_exit.clock_reset_vif = clock_reset_vif;
        timed_exit.wanted_gap = fault.kind - RegisterFaultHidesChangeAtOnce;
        return timed_exit;
      end
      RegisterFaultForgetsFdiInRetrain: begin
        slow = register_slow_retrain_sequence::type_id::create("stimulus");
        slow.link_checker = env.link_checker;
        return slow;
      end
      RegisterFaultHidesChangeOfCutRetrain, RegisterFaultHidesChangeBeforeLinkReset,
      RegisterFaultHidesChangeToTarget, RegisterFaultInventsChangeOfCutRetrain,
      RegisterFaultCountsSoftwareRepair, RegisterFaultIgnoresRequestedWidth,
      RegisterFaultInvertsRequestedWidth,
      RegisterFaultTakesRequestedTooSoon: begin
        cut = register_cut_retrain_sequence::type_id::create("stimulus");
        cut.clock_reset_vif = clock_reset_vif;
        cut.only_ends = fault.kind inside {RegisterFaultHidesChangeOfCutRetrain,
                                           RegisterFaultHidesChangeBeforeLinkReset,
                                           RegisterFaultInventsChangeOfCutRetrain};
        cut.only_keeps = fault.kind == RegisterFaultInventsChangeOfCutRetrain;
        cut.only_targets = fault.kind == RegisterFaultHidesChangeToTarget;
        cut.only_repairs = fault.kind inside {RegisterFaultCountsSoftwareRepair,
                                              RegisterFaultIgnoresRequestedWidth};
        return cut;
      end
      RegisterFaultHidesChangeBeforeControllerReset: begin
        register_cut_by_reset_sequence by_reset =
            register_cut_by_reset_sequence::type_id::create("stimulus");
        by_reset.clock_reset_vif = clock_reset_vif;
        return by_reset;
      end
      RegisterFaultShowsNoSeverity, RegisterFaultShowsBothSeverities: begin
        race = register_severity_race_sequence::type_id::create("stimulus");
        race.clock_reset_vif = clock_reset_vif;
        return race;
      end
      RegisterFaultLosesTriggerAfterLinkReset: begin
        register_reset_at_trigger_sequence at_trigger =
            register_reset_at_trigger_sequence::type_id::create("stimulus");
        at_trigger.clock_reset_vif = clock_reset_vif;
        return at_trigger;
      end
      RegisterFaultShowsOtherWrite, RegisterFaultChangesOverwrittenData: begin
        writers = register_two_writers_sequence::type_id::create("stimulus");
        writers.clock_reset_vif = clock_reset_vif;
        return writers;
      end
      RegisterFaultLogsOpenWaitTwice: begin
        dead = register_dead_remote_sequence::type_id::create("stimulus");
        dead.clock_reset_vif = clock_reset_vif;
        dead.timeout_cycles = timeout_cycles;
        dead.threshold = env.m_adapter_register_agent.driver.access_threshold;
        return dead;
      end
      RegisterFaultKeepsOldReason: return create_fresh_reason_sequence();
      RegisterFaultChangesFirstFatal, RegisterFaultKeepsOldFirstFatal: begin
        fatal = register_first_fatal_sequence::type_id::create("stimulus");
        fatal.clock_reset_vif = clock_reset_vif;
        return fatal;
      end
      RegisterFaultTakesRefusedWrite, RegisterFaultRefusesLess,
      RegisterFaultTakesRemotePart, RegisterFaultLeavesProtocolPart,
      RegisterFaultLinkResetChangesPart,
      RegisterFaultResetKeepsPart, RegisterFaultHidesPart, RegisterFaultChangesPhyDefaults,
      RegisterFaultKeepsPhyDefaults,
      RegisterFaultChangesVoltageSwing, RegisterFaultChangesClockMode,
      RegisterFaultChangesClockPhase,
      RegisterFaultChangesRecalibration,
      RegisterFaultChangesHalfWidth, RegisterFaultSendsOtherModule: begin
        part = register_part_capability_sequence::type_id::create("stimulus");
        part.clock_reset_vif = clock_reset_vif;
        return part;
      end
      RegisterFaultTakesRemoteCapability, RegisterFaultLeavesProtocolCapability,
      RegisterFaultTakesFasterSpeed,
      RegisterFaultTakesOtherWidth,
      RegisterFaultChangesDataRate: begin
        capability =
            register_link_capability_sequence::type_id::create("stimulus");
        capability.clock_reset_vif = clock_reset_vif;
        return capability;
      end
      RegisterFaultFreezesTarget, RegisterFaultChangesWrittenTarget:
        return create_target_default_sequence();
      RegisterFaultLogsLongPulseTwice, RegisterFaultLogsLastingErrorTwice,
      RegisterFaultShowsReportedErrorsOnly,
      RegisterFaultInvertsSeverity, RegisterFaultIgnoresMask, RegisterFaultMasksStatus,
      RegisterFaultSignalsTwice,
      RegisterFaultInventsSignal, RegisterFaultHidesPhyError, RegisterFaultRaisesFatalWithOther,
      RegisterFaultRaisesFatalWhenMasked, RegisterFaultKeepsLinkAfterFatal: begin
        register_error_signal_sequence signals =
            register_error_signal_sequence::type_id::create("stimulus");
        signals.clock_reset_vif = clock_reset_vif;
        return signals;
      end
      RegisterFaultChangesNeighbor, RegisterFaultLosesBusWrite, RegisterFaultLosesRemoteWrite,
      RegisterFaultLosesProtocolWrite, RegisterFaultKeepsOverLinkReset,
      RegisterFaultLinkResetEndsTimer,
      RegisterFaultChangesOtherBytes, RegisterFaultLosesPartOfField, RegisterFaultChangesTimerReset,
      RegisterFaultFillsEmptyWord, RegisterFaultHidesStatus, RegisterFaultHidesLoggedError,
      RegisterFaultKeepsTakenJob,
      RegisterFaultLosesCommand, RegisterFaultMergesPops, RegisterFaultHidesChoice,
      RegisterFaultForgetsControllerReset,
      RegisterFaultHidesTrainerFlag, RegisterFaultKeepsTrainerFlag, RegisterFaultTakesRefusedWords,
      RegisterFaultSwapsWordsInPhy, RegisterFaultKeepsOldVendorId: begin
        vendor = register_vendor_sequence::type_id::create("stimulus");
        vendor.clock_reset_vif = clock_reset_vif;
        return vendor;
      end
      RegisterFaultRefusesOneRegister, RegisterFaultRefusesOneFromProtocol:
        return register_both_ways_sequence::type_id::create("stimulus");
      RegisterFaultHidesLinkEventInterrupt, RegisterFaultHidesLinkErrorInterrupt,
      RegisterFaultHidesTrainingInterrupt, RegisterFaultHidesWordErrorInterrupt,
      RegisterFaultForcesLinkEventInterrupt, RegisterFaultForcesLinkErrorInterrupt,
      RegisterFaultForcesTrainingInterrupt, RegisterFaultForcesWordErrorInterrupt: begin
        interrupts = register_interrupt_sequence::type_id::create("stimulus");
        interrupts.clock_reset_vif = clock_reset_vif;
        return interrupts;
      end
      RegisterFaultHidesBusy, RegisterFaultKeepsBusy, RegisterFaultKeepsStart,
      RegisterFaultKeepsBusyOnceTried,
      RegisterFaultMissesChange, RegisterFaultHidesBusyFromPhy, RegisterFaultHidesBusyOnceTaken,
      RegisterFaultKeepsBusyInTrainError: begin
        repair = register_link_test_sequence::type_id::create("stimulus");
        repair.clock_reset_vif = clock_reset_vif;
        repair.tries_each_time = fault.kind == RegisterFaultKeepsBusyOnceTried;
        return repair;
      end
      RegisterFaultChangesPhyStatus, RegisterFaultChangesAdjustment, RegisterFaultShowsFasterLink,
      RegisterFaultChangesLanes, RegisterFaultChangesStates,
      RegisterFaultChangesOldestState, RegisterFaultHidesTrainingTimeout,
      RegisterFaultHidesHandshakeTimeout,
      RegisterFaultHidesRemoteLinkError, RegisterFaultHidesErrorFromPhy,
      RegisterFaultHidesInternalError,
      RegisterFaultInventsPhyEvent,
      RegisterFaultRestoresPhyEvent:
        return create_phy_log_sequence();
      RegisterFaultLosesTrainingStart, RegisterFaultHidesTrainingStart,
      RegisterFaultTakesStartInTraining,
      RegisterFaultKeepsStartAfterTraining, RegisterFaultKeepsStartAfterError,
      RegisterFaultKeepsUnknownStart,
      RegisterFaultHidesStartFromProtocol, RegisterFaultHidesRetrainFromProtocol,
      RegisterFaultInventsTrainingStart:
        return create_training_start_sequence();
      RegisterFaultChangesPhySetting, RegisterFaultSwapsReportEnables, RegisterFaultExceedsMaxWidth,
      RegisterFaultTakesTestAsAggregate,
      RegisterFaultChangesThreshold, RegisterFaultChangesChipChoice,
      RegisterFaultChangesLaneMap, RegisterFaultChangesTermination,
      RegisterFaultLosesResume, RegisterFaultKeepsResume, RegisterFaultInventsResume:
        return create_phy_setting_sequence();
      RegisterFaultLinkResetKeepsValue, RegisterFaultLinkResetClearsSticky:
        return create_link_reset_sequence();
      RegisterFaultKeepsResumeForNextPause, RegisterFaultShowsOldResume:
        return create_pause_sequence();
      RegisterFaultChangesHeldData, RegisterFaultShowsPoisonedData, RegisterFaultSetsTriggerAgain:
        return register_mailbox_sequence::type_id::create("stimulus");
      RegisterFaultLowersDefaultSpeed, RegisterFaultChangesDefaultFormat:
        return create_reset_value_sequence();
      RegisterFaultChangesRemoteValue, RegisterFaultChangesProtocolValue:
        return register_traffic_sequence::type_id::create("stimulus");
      RegisterFaultDeniesBusAccess, RegisterFaultChangesBusValue, RegisterFaultRefusesRemoteAccess,
      RegisterFaultLosesRemoteBytes, RegisterFaultRefusesProtocolAccess,
      RegisterFaultLosesProtocolBytes,
      RegisterFaultKeepsPartOfField:
        return register_byte_enable_sequence::type_id::create("stimulus");
      default: return super.create_register_sequence();
    endcase
  endfunction
endclass
