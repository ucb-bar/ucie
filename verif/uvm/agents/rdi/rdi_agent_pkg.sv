// RDI agent. The Upper Layer is the Adapter, and the Lower Layer is the
// PHY.
package rdi_agent_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import layer_types_pkg::*;
  import agent_common_pkg::*;
  import sideband_packet_pkg::*;
  import layer_agent_pkg::*;
  `include "uvm_macros.svh"
  `include "agent_macros.svh"

  `uvm_analysis_imp_decl(_message)
  `uvm_analysis_imp_decl(_left)

  typedef layer_seq_item rdi_seq_item;
  typedef layer_sequencer rdi_sequencer;
  typedef layer_upper_driver #(virtual rdi_if) rdi_adapter_driver;
  typedef layer_lower_driver #(virtual rdi_if) rdi_phy_driver;

  typedef layer_state_sequence rdi_state_sequence;
  typedef layer_data_sequence rdi_data_sequence;
  typedef layer_packet_sequence rdi_packet_sequence;
  typedef layer_random_upper_sequence rdi_random_adapter_sequence;
  typedef layer_random_lower_sequence rdi_random_phy_sequence;
  typedef layer_error_sequence rdi_error_sequence;

  `include "rdi_config.svh"
  `include "rdi_receive_checker.svh"
  `include "rdi_receive_coverage.svh"
  `include "rdi_monitor.svh"
  `include "rdi_agent.svh"
  `include "rdi_message_checker.svh"
endpackage
