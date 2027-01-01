// Tests of the sideband agent against a second one
package sideband_selftest_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import test_common_pkg::*;
  import sideband_packet_pkg::*;
  import sideband_agent_pkg::*;
  `include "uvm_macros.svh"

  `include "sideband_selftest_scoreboard.svh"
  `include "sideband_selftest_env.svh"
  `include "sideband_selftest_random_test.svh"
  `include "sideband_selftest_parallel_test.svh"
  `include "sideband_selftest_error_test.svh"
  `include "sideband_lone_header_sequence.svh"
  `include "sideband_selftest_lost_data_test.svh"
endpackage
