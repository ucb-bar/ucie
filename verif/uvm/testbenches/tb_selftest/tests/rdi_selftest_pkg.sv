// Loop tests with an Adapter and a PHY on RDI
package rdi_selftest_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import rdi_agent_pkg::*;
  import layer_selftest_pkg::*;
  `include "uvm_macros.svh"

  `include "rdi_selftest_random_test.svh"
  `include "rdi_selftest_directed_test.svh"
  `include "rdi_selftest_error_test.svh"
  `include "rdi_selftest_packet_test.svh"
  `include "rdi_selftest_reset_test.svh"
  `include "rdi_selftest_clocks_test.svh"
endpackage
