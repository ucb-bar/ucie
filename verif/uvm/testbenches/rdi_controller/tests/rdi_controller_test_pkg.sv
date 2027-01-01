// Tests of the RDI controller with an Adapter, a remote and a model of the
// training
package rdi_controller_test_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import test_common_pkg::*;
  import layer_types_pkg::*;
  import sideband_packet_pkg::*;
  import sideband_agent_pkg::*;
  import layer_agent_pkg::*;
  import rdi_agent_pkg::*;
  import verif_cfg_pkg::PM_NAK_FLOOR;
  import verif_cfg_pkg::PM_DEADLINE;
  import verif_cfg_pkg::PM_RETRY_FLOOR;
  `include "uvm_macros.svh"

  `uvm_analysis_imp_decl(_event)
  `uvm_analysis_imp_decl(_message)
  `uvm_analysis_imp_decl(_layer)
  `uvm_analysis_imp_decl(_receive)
  `uvm_analysis_imp_decl(_packet)
  `uvm_analysis_imp_decl(_link)
  `uvm_analysis_imp_decl(_timeout)
  `uvm_analysis_imp_decl(_outcome)
  `uvm_analysis_imp_decl(_report)
  `uvm_analysis_imp_decl(_cause)

  // 8 ms of the spec are too long to occur often in a run
  parameter int unsigned HANDSHAKE_TIMEOUT = 4000;

  // 64 bits and 32 UI low at 800 MHz. No response arrives faster, and two
  // messages of the remote are never closer together
  parameter realtime MESSAGE_TIME = 120ns;

  `include "remote_phy_partner.svh"
  `include "sideband_queue_config.svh"
  `include "sideband_queue_model.svh"
  `include "link_training_model.svh"
  `include "training_order_checker.svh"
  `include "lane_traffic_model.svh"
  `include "remote_request_sequence.svh"
  `include "answer_and_ask_sequence.svh"
  `include "mainband_gate_model.svh"
  `include "phy_moment_collector.svh"
  `include "refused_packet_checker.svh"
  `include "taken_message_checker.svh"
  `include "timeout_report_checker.svh"
  `include "faulty_timeout_checker.svh"
  `include "faulty_clock_checker.svh"
  `include "request_outcome_checker.svh"
  `include "faulty_outcome_checker.svh"
  `include "phy_report_checker.svh"
  `include "linkerror_cause_checker.svh"
  `include "faulty_report_checker.svh"
  `include "held_stall_driver.svh"
  `include "rdi_exchange_coverage.svh"
  `include "rdi_controller_rule_coverage.svh"
  `include "rdi_judge_watch.svh"
  `include "deaf_link_checker.svh"
  `include "rdi_controller_env.svh"
  `include "rdi_controller_test.svh"
  `include "rdi_foreign_packet_test.svh"
  `include "rdi_changed_timers_test.svh"
  `include "rdi_short_training_test.svh"
  `include "rdi_message_checker_test.svh"
  `include "rdi_unasked_response_test.svh"
  `include "rdi_sleep_granted_test.svh"
  `include "rdi_sleep_refused_test.svh"
  `include "rdi_refusal_time_test.svh"
  `include "rdi_restless_sleeper_test.svh"
  `include "rdi_open_request_test.svh"
  `include "rdi_short_linkerror_test.svh"
  `include "rdi_changed_entry_test.svh"
  `include "rdi_refused_sleep_exit_test.svh"
  `include "rdi_reset_test.svh"
  `include "rdi_held_answer_test.svh"
  `include "rdi_silent_remote_test.svh"
  `include "rdi_reserved_info_test.svh"
  `include "rdi_undefined_answer_test.svh"
  `include "rdi_unasked_stall_test.svh"
  `include "rdi_repeated_request_test.svh"
  `include "rdi_internal_reset_test.svh"
  `include "rdi_late_exit_test.svh"
  `include "rdi_unanswered_request_test.svh"
  `include "rdi_crossing_request_test.svh"
  `include "rdi_crossing_retrain_test.svh"
  `include "rdi_request_behind_answer_test.svh"
  `include "rdi_stalled_answer_test.svh"
  `include "rdi_outlived_answer_test.svh"
  `include "rdi_ordered_linkerror_test.svh"
  `include "rdi_late_active_test.svh"
  `include "rdi_active_in_refusal_test.svh"
  `include "rdi_crowded_moment_test.svh"
  `include "rdi_entry_moment_test.svh"
  `include "rdi_remote_exit_test.svh"
  `include "rdi_unanswered_active_test.svh"
  `include "rdi_silent_adapter_test.svh"
  `include "rdi_full_timeout_test.svh"
  `include "rdi_full_silence_test.svh"
  `include "rdi_full_drain_test.svh"
  `include "rdi_held_stall_test.svh"
  `include "rdi_failed_exit_test.svh"
  `include "prompt_message_sequence.svh"
  `include "rdi_lost_training_test.svh"
  `include "rdi_last_clock_test.svh"
  `include "rdi_failure_moment_test.svh"
  `include "rdi_timeout_in_active_test.svh"
  `include "rdi_more_requests_test.svh"
  `include "rdi_full_reset_test.svh"
  `include "rdi_overtaken_request_test.svh"
  `include "rdi_hasty_linkerror_test.svh"
endpackage
