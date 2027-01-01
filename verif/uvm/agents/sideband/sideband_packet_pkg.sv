// Sideband packet and the rules for its content. The sideband link and the
// configuration buses of RDI and FDI carry the same packets.
package sideband_packet_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  `include "uvm_macros.svh"
  `include "agent_macros.svh"

  `include "sideband_types.svh"
  `include "adapter_capabilities.svh"
  `include "sideband_message_types.svh"
  `include "sideband_message_table.svh"
  `include "sideband_packet.svh"
  `include "sideband_packet_checker.svh"
  `include "sleep_retry_timer.svh"
endpackage
