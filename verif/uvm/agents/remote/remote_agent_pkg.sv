// Link partner, written from the spec. It responds without delay by default
// and uses each option that the spec allows
package remote_agent_pkg;
  timeunit 1ns;
  timeprecision 100fs;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import sideband_packet_pkg::*;
  import sideband_agent_pkg::*;
  import mainband_pkg::*;
  import training_types_pkg::*;
  `include "uvm_macros.svh"

  `include "undefined_value.svh"
  `include "remote_choices.svh"
  `include "remote_link_status.svh"
  `include "remote_power.svh"
  `include "message_spoiler.svh"
  `include "remote_message_port.svh"
  `include "remote_transmitter.svh"
  `include "remote_receiver.svh"
  `include "remote_rdi_partner.svh"
  `include "remote_data_source.svh"

  `include "remote_activity.svh"
  `include "transmit_test_requester.svh"
  `include "transmit_test_responder.svh"
  `include "receive_test_requester.svh"
  `include "receive_test_responder.svh"
  `include "remote_recalibration.svh"

  `include "remote_state.svh"
  `include "remote_exchange_state.svh"
  `include "remote_sbinit_state.svh"
  `include "remote_reset_state.svh"
  `include "remote_param_state.svh"
  `include "remote_done_state.svh"
  `include "remote_repairclk_state.svh"
  `include "remote_repairval_state.svh"
  `include "remote_reversalmb_state.svh"
  `include "remote_repairmb_state.svh"
  `include "remote_test_state.svh"
  `include "remote_speedidle_state.svh"
  `include "remote_rxclkcal_state.svh"
  `include "remote_linkspeed_state.svh"
  `include "remote_repair_state.svh"
  `include "remote_linkinit_state.svh"
  `include "remote_active_state.svh"
  `include "remote_phyretrain_state.svh"
  `include "remote_link_partner.svh"
endpackage
