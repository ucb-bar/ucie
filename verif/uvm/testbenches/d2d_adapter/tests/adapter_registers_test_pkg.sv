// Tests of the Adapter on the design with its register block
package adapter_registers_test_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import register_bus_types_pkg::*;
  import register_bus_agent_pkg::*;
  import adapter_register_types_pkg::*;
  import fdi_agent_pkg::*;
  import adapter_test_pkg::*;
  import link_registers_pkg::*;
  import link_register_model_pkg::*;
  import agent_common_pkg::*;
  import test_common_pkg::*;
  import sideband_packet_pkg::*;
  import sideband_agent_pkg::*;
  import layer_types_pkg::*;
  import layer_agent_pkg::*;
  `include "uvm_macros.svh"
  `include "agent_macros.svh"

  `uvm_analysis_imp_decl(_bus_request)
  `uvm_analysis_imp_decl(_bus)
  `uvm_analysis_imp_decl(_order)
  `uvm_analysis_imp_decl(_protocol)
  `uvm_analysis_imp_decl(_value_rule)
  `uvm_analysis_imp_decl(_status_rule)
  `uvm_analysis_imp_decl(_log_rule)
  `uvm_analysis_imp_decl(_error_rule)
  `uvm_analysis_imp_decl(_test_rule)
  `uvm_analysis_imp_decl(_vendor_rule)
  `uvm_analysis_imp_decl(_interrupt_rule)
  `uvm_analysis_imp_decl(_condition_rule)
  `uvm_analysis_imp_decl(_overflow_rule)
  `uvm_analysis_imp_decl(_start_rule)
  `uvm_analysis_imp_decl(_setting_rule)
  `uvm_analysis_imp_decl(_flag_rule)
  `uvm_analysis_imp_decl(_phy_rule)
  `uvm_analysis_imp_decl(_answer_rule)
  `uvm_analysis_imp_decl(_choice)

  typedef class error_signal_checker;

  // Build of this design defines the addresses of the blocks and of the
  // mailbox
  `include "design_register_model.svh"

  function automatic design_register_model create_link_registers(string name);
    design_register_model model = design_register_model::type_id::create(name);
    adapter_design_s built;
    if (!uvm_config_db #(adapter_design_s)::get(null, "uvm_test_top", "design",
                                                built))
      `uvm_fatal("no_design", "no adapter_design_s named design")
    model.timeout_default = built.timeout;
    model.block_base = '{ADAPTER_AND_PHY_BASE, PHY_VENDOR_BASE,
                         ADAPTER_VENDOR_BASE};
    model.block = '{RegisterBlockD2dAndPhy, RegisterBlockPhyVendor, RegisterBlockAdapterVendor};
    model.mailbox_base = MAILBOX_BASE;
    model.build();
    return model;
  endfunction

  // Bus address of the register that a sideband request selects. An address
  // outside all blocks returns all ones
  function automatic bit [ADDRESS_BITS-1:0] bus_address_of(
      link_register_model model, sideband_packet request, int unsigned word);
    bit [3:0] locator = request.address[23:20];
    int unsigned address = request.address[19:0] +
                           word * link_register_model::WORD_BYTES;
    if (is_configuration_access(request.opcode)) begin
      if (locator != 0) return '1;
    end else if (locator >= link_register_model::LOCATORS ||
                 address >= (locator == 0 ? 2 * BLOCK_BYTES : BLOCK_BYTES))
      return '1;
    else address += model.block_base[locator];
    return address >> ADDRESS_BITS == 0 ? address : '1;
  endfunction

  `include "software_register_driver.svh"
  `include "software_mailbox_driver.svh"
  `include "register_value_checker.svh"
  `include "mailbox_register_monitor.svh"
  `include "logged_event.svh"
  `include "first_fatal_error.svh"
  `include "link_status_checker.svh"
  `include "error_signal_checker.svh"
  `include "link_condition_checker.svh"
  `include "receiver_overflow_checker.svh"
  `include "training_start_checker.svh"
  `include "phy_setting_checker.svh"
  `include "trainer_flag_checker.svh"
  `include "phy_log_checker.svh"
  `include "link_test_checker.svh"
  `include "vendor_register.svh"
  `include "vendor_register_map.svh"
  `include "vendor_register_checker.svh"
  `include "register_answer_checker.svh"
  `include "interrupt_checker.svh"
  `include "capability_log_checker.svh"
  `include "register_rule_coverage.svh"
  `include "adapter_registers_env.svh"
  `include "known_register_sequence.svh"
  `include "register_random_packet_sequence.svh"
  `include "byte_write_sequence.svh"
  `include "register_base_sequence.svh"
  `include "link_default_sequence.svh"
  `include "register_reset_value_sequence.svh"
  `include "register_traffic_sequence.svh"
  `include "register_random_traffic_sequence.svh"
  `include "register_byte_enable_sequence.svh"
  `include "register_mailbox_sequence.svh"
  `include "register_mailbox_exit_sequence.svh"
  `include "register_lost_request_sequence.svh"
  `include "register_canceled_request_sequence.svh"
  `include "register_error_request_sequence.svh"
  `include "register_status_sequence.svh"
  `include "register_controller_reset_sequence.svh"
  `include "register_held_access_sequence.svh"
  `include "register_dead_remote_sequence.svh"
  `include "register_fresh_reason_sequence.svh"
  `include "register_withdrawn_request_sequence.svh"
  `include "register_sideband_fault_sequence.svh"
  `include "register_first_fatal_sequence.svh"
  `include "register_exit_error_sequence.svh"
  `include "register_error_signal_sequence.svh"
  `include "register_error_behind_fatal_sequence.svh"
  `include "register_training_read_sequence.svh"
  `include "register_read_sequence.svh"
  `include "register_held_reset_sequence.svh"
  `include "register_part_capability_sequence.svh"
  `include "register_link_capability_sequence.svh"
  `include "register_target_default_sequence.svh"
  `include "register_link_test_sequence.svh"
  `include "register_vendor_sequence.svh"
  `include "register_every_word_sequence.svh"
  `include "register_both_ways_sequence.svh"
  `include "register_interrupt_sequence.svh"
  `include "register_reset_event_sequence.svh"
  `include "register_cut_by_reset_sequence.svh"
  `include "register_pause_sequence.svh"
  `include "register_link_reset_sequence.svh"
  `include "register_forged_answer_sequence.svh"
  `include "config_flood_sequence.svh"
  `include "register_overflow_sequence.svh"
  `include "register_phy_log_sequence.svh"
  `include "register_training_start_sequence.svh"
  `include "register_state_access_sequence.svh"
  `include "register_phy_setting_sequence.svh"
  `include "register_link_change_sequence.svh"
  `include "register_timed_exit_sequence.svh"
  `include "register_slow_retrain_sequence.svh"
  `include "register_failed_retrain_sequence.svh"
  `include "register_cut_retrain_sequence.svh"
  `include "register_severity_race_sequence.svh"
  `include "register_two_writers_sequence.svh"
  `include "register_cut_exchange_sequence.svh"
  `include "register_given_up_exchange_sequence.svh"
  `include "register_failure_at_exit_sequence.svh"
  `include "register_start_at_reset_sequence.svh"
  `include "register_reset_at_trigger_sequence.svh"
  `include "register_reset_in_error_sequence.svh"
  `include "register_base_test.svh"
  `include "register_reset_value_test.svh"
  `include "register_traffic_test.svh"
  `include "register_random_packet_test.svh"
  `include "register_byte_enable_test.svh"
  `include "register_mailbox_test.svh"
  `include "register_mailbox_exit_test.svh"
  `include "register_lost_request_test.svh"
  `include "register_canceled_request_test.svh"
  `include "register_error_request_test.svh"
  `include "register_poisoned_answer_test.svh"
  `include "register_status_test.svh"
  `include "register_late_stop_test.svh"
  `include "register_severity_race_test.svh"
  `include "register_two_writers_test.svh"
  `include "register_cut_exchange_test.svh"
  `include "register_given_up_exchange_test.svh"
  `include "register_failure_at_exit_test.svh"
  `include "register_start_at_reset_test.svh"
  `include "register_reset_in_error_test.svh"
  `include "register_failed_exchange_test.svh"
  `include "register_late_error_test.svh"
  `include "register_controller_reset_test.svh"
  `include "register_held_access_test.svh"
  `include "register_held_reset_test.svh"
  `include "register_dead_remote_test.svh"
  `include "register_reported_timeout_test.svh"
  `include "register_fresh_reason_test.svh"
  `include "register_withdrawn_request_test.svh"
  `include "register_sideband_fault_test.svh"
  `include "register_first_fatal_test.svh"
  `include "register_exit_error_test.svh"
  `include "register_error_signal_test.svh"
  `include "register_error_behind_fatal_test.svh"
  `include "register_training_read_test.svh"
  `include "register_part_capability_test.svh"
  `include "register_link_capability_test.svh"
  `include "register_target_default_test.svh"
  `include "register_link_test_test.svh"
  `include "register_vendor_test.svh"
  `include "register_every_word_test.svh"
  `include "register_both_ways_test.svh"
  `include "register_interrupt_test.svh"
  `include "register_reset_event_test.svh"
  `include "register_cut_by_reset_test.svh"
  `include "register_pause_test.svh"
  `include "register_link_reset_test.svh"
  `include "register_forged_answer_test.svh"
  `include "register_overflow_test.svh"
  `include "register_phy_log_test.svh"
  `include "register_training_start_test.svh"
  `include "register_state_access_test.svh"
  `include "register_phy_setting_test.svh"
  `include "register_link_change_test.svh"
  `include "register_left_in_retrain_test.svh"
  `include "register_slow_retrain_test.svh"
  `include "register_failed_retrain_test.svh"
  `include "register_cut_retrain_test.svh"
  `include "register_starved_mailbox_test.svh"
  `include "register_long_stall_test.svh"
  `include "register_repeated_start_sequence.svh"
  `include "register_repeated_start_test.svh"

  // Wrong observations that the checkers get, to show that each rule detects
  // its violation
  typedef enum int {
    RegisterFaultDeniesBusAccess,
    RegisterFaultChangesBusValue,
    RegisterFaultSetsTriggerAgain,
    RegisterFaultRefusesRemoteAccess,
    RegisterFaultRefusesOneRegister,
    RegisterFaultRefusesOneFromProtocol,
    RegisterFaultChangesRemoteValue,
    RegisterFaultRefusesProtocolAccess,
    RegisterFaultChangesProtocolValue,
    RegisterFaultLosesProtocolBytes,
    RegisterFaultKeepsPartOfField,
    RegisterFaultLosesRemoteBytes,
    RegisterFaultHidesLog,
    RegisterFaultInventsLog,
    RegisterFaultLogsLongPulseTwice,
    RegisterFaultShowsReportedErrorsOnly,
    RegisterFaultLogsLastingErrorTwice,
    RegisterFaultLogsErrorAtReset,
    RegisterFaultLogsOpenWaitTwice,
    RegisterFaultInvertsLinkState,
    RegisterFaultChangesFormat,
    RegisterFaultHidesExchange,
    RegisterFaultShowsOldExchange,
    RegisterFaultShowsFailedExchange,
    RegisterFaultCountsLateAdvertisement,
    RegisterFaultHidesExchangeAfterRetrain,
    RegisterFaultChangesReason,
    RegisterFaultKeepsOldReason,
    RegisterFaultKeepsOldFirstFatal,
    RegisterFaultKeepsOldOverflowKind,
    RegisterFaultNamesSecondStack,
    RegisterFaultChangesFirstFatal,
    RegisterFaultHidesAdvertisement,
    RegisterFaultInventsAdvertisement,
    RegisterFaultSucceedsAfterReset,
    RegisterFaultSendsCanceledRequest,
    RegisterFaultAnswersAfterLinkReset,
    RegisterFaultSucceedsAfterLinkReset,
    RegisterFaultLosesTriggerAfterLinkReset,
    RegisterFaultChangesOverwrittenData,
    RegisterFaultChangesHeldData,
    RegisterFaultShowsPoisonedData,
    RegisterFaultRepeatsRetrain,
    RegisterFaultLowersDefaultSpeed,
    RegisterFaultChangesDefaultFormat,
    RegisterFaultShowsOtherWrite,
    RegisterFaultInvertsSeverity,
    RegisterFaultIgnoresMask,
    RegisterFaultMasksStatus,
    RegisterFaultSignalsTwice,
    RegisterFaultInventsSignal,
    RegisterFaultHidesPhyError,
    RegisterFaultRaisesFatalWithOther,
    RegisterFaultRaisesFatalWhenMasked,
    RegisterFaultKeepsLinkAfterFatal,
    RegisterFaultKeepsFatalSignal,
    RegisterFaultLosesFatalAtExit,
    RegisterFaultLosesFatalAfterExit,
    RegisterFaultLosesErrorAtExit,
    RegisterFaultTakesRemotePart,
    RegisterFaultLeavesProtocolPart,
    RegisterFaultLinkResetChangesPart,
    RegisterFaultResetKeepsPart,
    RegisterFaultHidesPart,
    RegisterFaultChangesPhyDefaults,
    RegisterFaultKeepsPhyDefaults,
    RegisterFaultChangesVoltageSwing,
    RegisterFaultChangesClockMode,
    RegisterFaultChangesClockPhase,
    RegisterFaultChangesDataRate,
    RegisterFaultTakesRemoteCapability,
    RegisterFaultLeavesProtocolCapability,
    RegisterFaultTakesFasterSpeed,
    RegisterFaultTakesOtherWidth,
    RegisterFaultFreezesTarget,
    RegisterFaultChangesWrittenTarget,
    RegisterFaultTakesRefusedWrite,
    RegisterFaultRefusesLess,
    RegisterFaultChangesNeighbor,
    RegisterFaultLosesBusWrite,
    RegisterFaultLosesRemoteWrite,
    RegisterFaultLosesProtocolWrite,
    RegisterFaultKeepsOverLinkReset,
    RegisterFaultForgetsControllerReset,
    RegisterFaultFillsEmptyWord,
    RegisterFaultHidesStatus,
    RegisterFaultHidesLoggedError,
    RegisterFaultKeepsTakenJob,
    RegisterFaultLosesCommand,
    RegisterFaultMergesPops,
    RegisterFaultHidesTrainerFlag,
    RegisterFaultKeepsTrainerFlag,
    RegisterFaultHidesChoice,
    RegisterFaultTakesRefusedWords,
    RegisterFaultSwapsWordsInPhy,
    RegisterFaultKeepsOldVendorId,
    RegisterFaultLinkResetEndsTimer,
    RegisterFaultTakesWriteInReset,
    RegisterFaultLosesStickyWrite,
    RegisterFaultSilentInReset,
    RegisterFaultChangesOtherBytes,
    RegisterFaultLosesPartOfField,
    RegisterFaultChangesTimerReset,
    RegisterFaultHidesLinkEventInterrupt,
    RegisterFaultHidesLinkErrorInterrupt,
    RegisterFaultHidesTrainingInterrupt,
    RegisterFaultHidesWordErrorInterrupt,
    RegisterFaultForcesLinkEventInterrupt,
    RegisterFaultForcesLinkErrorInterrupt,
    RegisterFaultForcesTrainingInterrupt,
    RegisterFaultForcesWordErrorInterrupt,
    RegisterFaultHidesBusy,
    RegisterFaultKeepsBusy,
    RegisterFaultKeepsStart,
    RegisterFaultKeepsBusyOnceTried,
    RegisterFaultMissesChange,
    RegisterFaultHidesBusyFromPhy,
    RegisterFaultHidesBusyOnceTaken,
    RegisterFaultKeepsBusyInTrainError,
    RegisterFaultLinkResetKeepsValue,
    RegisterFaultLinkResetClearsSticky,
    RegisterFaultChangesRecalibration,
    RegisterFaultChangesHalfWidth,
    RegisterFaultSendsOtherModule,
    RegisterFaultChangesLinkWidth,
    RegisterFaultChangesLinkSpeed,
    RegisterFaultInvertsTraining,
    RegisterFaultForgetsFdiInRetrain,
    RegisterFaultShowsUnusedFeature,
    RegisterFaultShowsRetryError,
    RegisterFaultHidesBandwidthChange,
    RegisterFaultHidesChangeInRetrain,
    RegisterFaultHidesChangeAtOnce,
    RegisterFaultHidesChangeAfter1,
    RegisterFaultHidesChangeAfter2,
    RegisterFaultHidesChangeAfter3,
    RegisterFaultHidesChangeOfCutRetrain,
    RegisterFaultHidesChangeBeforeLinkReset,
    RegisterFaultHidesChangeBeforeControllerReset,
    RegisterFaultShowsNoSeverity,
    RegisterFaultShowsBothSeverities,
    RegisterFaultHidesChangeToTarget,
    RegisterFaultCountsSoftwareRepair,
    RegisterFaultIgnoresRequestedWidth,
    RegisterFaultInvertsRequestedWidth,
    RegisterFaultTakesRequestedTooSoon,
    RegisterFaultHidesEndOfWorseLink,
    RegisterFaultKeepsLinkAfterOverflow,
    RegisterFaultHidesOverflowSignal,
    RegisterFaultChangesOverflowKind,
    RegisterFaultLosesTrainingStart,
    RegisterFaultHidesTrainingStart,
    RegisterFaultTakesStartInTraining,
    RegisterFaultKeepsStartAfterTraining,
    RegisterFaultKeepsUnknownStart,
    RegisterFaultKeepsStartAfterError,
    RegisterFaultHidesStartFromProtocol,
    RegisterFaultHidesRetrainFromProtocol,
    RegisterFaultInventsTrainingStart,
    RegisterFaultChangesPhySetting,
    RegisterFaultSwapsReportEnables,
    RegisterFaultExceedsMaxWidth,
    RegisterFaultTakesTestAsAggregate,
    RegisterFaultChangesChipChoice,
    RegisterFaultChangesThreshold,
    RegisterFaultChangesLaneMap,
    RegisterFaultChangesTermination,
    RegisterFaultLosesResume,
    RegisterFaultKeepsResume,
    RegisterFaultInventsResume,
    RegisterFaultKeepsResumeForNextPause,
    RegisterFaultShowsOldResume,
    RegisterFaultInventsBandwidthChange,
    RegisterFaultInventsChangeOfCutRetrain,
    RegisterFaultChangesPhyStatus,
    RegisterFaultChangesAdjustment,
    RegisterFaultShowsFasterLink,
    RegisterFaultChangesLanes,
    RegisterFaultChangesStates,
    RegisterFaultChangesOldestState,
    RegisterFaultHidesTrainingTimeout,
    RegisterFaultHidesHandshakeTimeout,
    RegisterFaultHidesRemoteLinkError,
    RegisterFaultHidesErrorFromPhy,
    RegisterFaultHidesInternalError,
    RegisterFaultInventsPhyEvent,
    RegisterFaultRestoresPhyEvent
  } register_fault_e;

  `include "register_fault.svh"
  `include "faulty_value_checker.svh"
  `include "faulty_status_checker.svh"
  `include "faulty_signal_checker.svh"
  `include "faulty_link_test_checker.svh"
  `include "faulty_vendor_checker.svh"
  `include "faulty_answer_checker.svh"
  `include "faulty_interrupt_checker.svh"
  `include "faulty_condition_checker.svh"
  `include "faulty_overflow_checker.svh"
  `include "faulty_start_checker.svh"
  `include "faulty_setting_checker.svh"
  `include "faulty_flag_checker.svh"
  `include "faulty_phy_log_checker.svh"
  `include "faulty_capability_checker.svh"
  `include "faulty_reset_checker.svh"
  `include "faulty_retrain_checker.svh"
  `include "silent_access_scoreboard.svh"
  `include "register_error_test.svh"
  `include "random_register_sequence.svh"

  function automatic void use_software_on_the_bus();
    sideband_register_sequence::type_id::set_type_override(
        random_register_sequence::get_type());
    adapter_env::type_id::set_type_override(adapter_registers_env::get_type());
    adapter_register_driver::type_id::set_type_override(
        software_register_driver::get_type());
  endfunction
endpackage
