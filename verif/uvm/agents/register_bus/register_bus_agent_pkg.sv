// Agent for the register bus that software uses
package register_bus_agent_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import register_bus_types_pkg::*;
  `include "uvm_macros.svh"

  `include "register_bus_item.svh"
  `include "register_bus_driver.svh"
  `include "register_bus_monitor.svh"
  `include "register_bus_agent.svh"
  `include "register_access_sequence.svh"
endpackage
