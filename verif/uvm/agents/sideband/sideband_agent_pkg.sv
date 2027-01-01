// Sideband agent. It models the remote on the serial link or on a bus with
// whole packets.
package sideband_agent_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import sideband_packet_pkg::*;
  `include "uvm_macros.svh"
  `include "agent_macros.svh"

  typedef enum int {SidebandTransportSerial, SidebandTransportParallel} sideband_transport_e;

  `uvm_analysis_imp_decl(_link)

  `include "sideband_config.svh"
  `include "sideband_open_requests.svh"
  `include "sideband_link_checker.svh"
  `include "sideband_channel_monitor.svh"
  `include "sideband_serial_channel_monitor.svh"
  `include "sideband_parallel_channel_monitor.svh"
  `include "sideband_monitor.svh"
  `include "sideband_sequencer.svh"
  `include "sideband_driver.svh"
  `include "sideband_serial_driver.svh"
  `include "sideband_parallel_driver.svh"
  `include "sideband_packet_coverage.svh"
  `include "sideband_link_coverage.svh"
  `include "sideband_rule_coverage.svh"
  `include "sideband_agent.svh"

  `include "sideband_base_sequence.svh"
  `include "sideband_initialize_sequence.svh"
  `include "sideband_message_sequence.svh"
  `include "sideband_stall_sequence.svh"
  `include "sideband_register_sequence.svh"
  `include "sideband_random_sequence.svh"
  `include "sideband_error_sequence.svh"
  `include "sideband_state_partner.svh"
  `include "sideband_rdi_partner.svh"
  `include "sideband_adapter_partner.svh"
  `include "sideband_remote_sequence.svh"
endpackage
