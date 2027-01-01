// Agent for the pins above the Protocol Layer
package protocol_user_agent_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import layer_types_pkg::*;
  import protocol_user_types_pkg::*;
  `include "uvm_macros.svh"

  `include "protocol_user_config.svh"
  `include "protocol_user_item.svh"
  `include "protocol_user_event.svh"
  `include "protocol_user_driver.svh"
  `include "protocol_user_monitor.svh"
  `include "protocol_user_coverage.svh"
  `include "protocol_user_agent.svh"
  `include "protocol_user_word_sequence.svh"
  `include "protocol_user_request_sequence.svh"
  `include "protocol_user_enable_sequence.svh"
  `include "protocol_user_random_sequence.svh"
endpackage
