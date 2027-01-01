// Tests of a layer agent against a second one, for both RDI and FDI. Each test
// has the agent and its config as parameters
package layer_selftest_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import test_common_pkg::*;
  import layer_types_pkg::*;
  import sideband_packet_pkg::*;
  import sideband_agent_pkg::*;
  import layer_agent_pkg::*;
  `include "uvm_macros.svh"

  `include "layer_selftest_scoreboard.svh"
  `include "layer_selftest_env.svh"
  `include "layer_selftest_test.svh"
  `include "layer_selftest_directed_test.svh"
  `include "layer_selftest_error_test.svh"
  `include "layer_selftest_packet_test.svh"
  `include "layer_selftest_clocks_test.svh"
  `include "layer_selftest_reset_test.svh"
endpackage
