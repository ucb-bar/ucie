// Base classes and helpers shared by the tests of all testbenches
package test_common_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  `include "uvm_macros.svh"

  // Times in the log are in nanoseconds with three decimal places
  function automatic void set_time_format();
    localparam int NANOSECONDS = -9;
    localparam int DIGITS = 3;
    localparam int WIDTH = 12;
    $timeformat(NANOSECONDS, DIGITS, " ns", WIDTH);
  endfunction

  `include "situation_log.svh"
  `include "injected_fault.svh"
  `include "agent_base_test.svh"
endpackage
