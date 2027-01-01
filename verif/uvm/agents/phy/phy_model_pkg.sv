// PHY behind the analog port that provides exactly the behavior the
// controller requires and nothing beyond it
package phy_model_pkg;
  timeunit 1ns;
  timeprecision 100fs;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import mainband_pkg::*;
  `include "uvm_macros.svh"

  // Whether a word contains samples of a disabled Receiver
  typedef struct packed {
    bit data;
    bit valid;
    bit track;
  } noisy_receivers_s;

  `include "clock_lane_script.svh"
  `include "valid_lane_script.svh"
  `include "leading_samples.svh"
  `include "phy_model_config.svh"
  `include "transmit_word_monitor.svh"
  `include "phy_transmitter.svh"
  `include "clock_repair_front_end.svh"
  `include "receiver_enables.svh"
  `include "phy_receiver.svh"
  `include "phy_model.svh"
endpackage
