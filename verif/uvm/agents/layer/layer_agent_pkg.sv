// Models of both layers, with the checks and the coverage that RDI and FDI
// share
package layer_agent_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import layer_types_pkg::*;
  import sideband_packet_pkg::*;
  import sideband_agent_pkg::*;
  `include "uvm_macros.svh"
  `include "agent_macros.svh"

  `uvm_analysis_imp_decl(_layer_event)

  `uvm_analysis_imp_decl(_flit)
  `uvm_analysis_imp_decl(_packet)
  `uvm_analysis_imp_decl(_event)

  `include "layer_error_types.svh"
  `include "layer_rule_types.svh"
  `include "layer_config.svh"
  `include "layer_seq_item.svh"
  `include "layer_event.svh"
  `include "layer_flit.svh"
  `include "layer_link_status.svh"
  `include "layer_permission.svh"

  `include "layer_clock_request.svh"
  `include "layer_speed_pins.svh"
  `include "layer_acknowledger.svh"
  `include "layer_broken_level.svh"
  `include "layer_packet_assembler.svh"
  `include "layer_config_channel.svh"
  `include "layer_sequencer.svh"
  `include "layer_driver.svh"
  `include "layer_upper_driver.svh"
  `include "layer_lower_driver.svh"

  `include "layer_pin_watcher.svh"
  `include "layer_pin_checker.svh"
  `include "layer_checker.svh"
  `include "layer_state_checker.svh"
  `include "layer_stall_checker.svh"
  `include "layer_clock_checker.svh"
  `include "layer_data_checker.svh"
  `include "layer_config_checker.svh"
  `include "layer_reset_checker.svh"
  `include "layer_monitor.svh"

  `include "layer_state_coverage.svh"
  `include "layer_handshake_coverage.svh"
  `include "layer_traffic_coverage.svh"
  `include "layer_rule_coverage.svh"
  `include "layer_agent.svh"

  `include "layer_base_sequence.svh"
  `include "layer_state_sequence.svh"
  `include "layer_command_sequence.svh"
  `include "layer_stall_sequence.svh"
  `include "layer_link_error_sequence.svh"
  `include "layer_data_sequence.svh"
  `include "layer_spoiled_burst_sequence.svh"
  `include "layer_report_sequence.svh"
  `include "layer_packet_sequence.svh"
  `include "layer_random_upper_sequence.svh"
  `include "layer_random_lower_sequence.svh"
  `include "layer_error_sequence.svh"
  `include "layer_remote_driver.svh"
  `include "layer_packet_agent.svh"
endpackage
