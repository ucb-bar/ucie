// FDI agent. The Upper Layer is the Protocol Layer, and the Lower Layer is
// the Adapter.
package fdi_agent_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import layer_types_pkg::*;
  import agent_common_pkg::*;
  import sideband_packet_pkg::*;
  import layer_agent_pkg::*;
  `include "uvm_macros.svh"
  `include "agent_macros.svh"

  `uvm_analysis_imp_decl(_event)
  `uvm_analysis_imp_decl(_flit)
  `uvm_analysis_imp_decl(_receiver)
  `uvm_analysis_imp_decl(_bring_up)
  `uvm_analysis_imp_decl(_format)

  typedef layer_seq_item fdi_seq_item;
  typedef layer_sequencer fdi_sequencer;

  typedef layer_state_sequence fdi_state_sequence;
  typedef layer_data_sequence fdi_data_sequence;
  typedef layer_packet_sequence fdi_packet_sequence;
  typedef layer_random_upper_sequence fdi_random_protocol_sequence;
  typedef layer_random_lower_sequence fdi_random_adapter_sequence;
  typedef layer_error_sequence fdi_error_sequence;

  `include "fdi_functions.svh"
  `include "fdi_config.svh"
  `include "fdi_protocol_driver.svh"
  `include "fdi_adapter_driver.svh"
  `include "fdi_receiver_checker.svh"
  `include "fdi_bring_up_checker.svh"
  `include "fdi_format_checker.svh"
  `include "fdi_monitor.svh"
  `include "fdi_link_coverage.svh"
  `include "fdi_rule_coverage.svh"
  `include "fdi_agent.svh"
endpackage
