// Items on the mainband Lanes, and the patterns that the spec defines for them
package mainband_pkg;
  timeunit 1ns;
  timeprecision 100fs;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  `include "uvm_macros.svh"
  `include "agent_macros.svh"

  `include "mainband_types.svh"
  `include "lane_scrambler.svh"
  typedef class lane_id_script;
  typedef class counted_errors;
  `include "pattern_settings.svh"
  `include "training_pattern.svh"
  `include "mainband_slice.svh"
  `include "clocked_sampler.svh"
  `include "repair_pattern_detector.svh"
  `include "pattern_judge.svh"
  `include "lane_id_script.svh"
  `include "counted_errors.svh"
  `include "channel_faults.svh"
  `include "wrong_ui_count.svh"
  `include "mainband_channel.svh"
  `include "data_group.svh"
  `include "data_lane_monitor.svh"
endpackage
