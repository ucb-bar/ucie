// Loop tests with a Protocol Layer and an Adapter on FDI
package fdi_selftest_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import fdi_agent_pkg::*;
  import layer_selftest_pkg::*;
  `include "uvm_macros.svh"

  `include "fdi_selftest_random_test.svh"
  `include "fdi_selftest_directed_test.svh"
  `include "fdi_selftest_error_test.svh"
  `include "fdi_selftest_packet_test.svh"
  `include "fdi_selftest_reset_test.svh"
  `include "fdi_selftest_clocks_test.svh"
endpackage
