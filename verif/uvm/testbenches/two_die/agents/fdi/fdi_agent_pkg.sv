// State pins of FDI, between a die's Adapter and its Protocol Layer. The
// Protocol Layer in the design never requests power management, so the agent
// sends these requests in its place.
package fdi_agent_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // Requests and states use the same codes, except for the first two
  typedef enum logic [3:0] {
    FdiStateReset = 4'h0,
    FdiStateActive = 4'h1,
    FdiStatePmnak = 4'h3,
    FdiStateL1 = 4'h4,
    FdiStateL2 = 4'h8,
    FdiStateLinkReset = 4'h9,
    FdiStateLinkError = 4'hA,
    FdiStateRetrain = 4'hB,
    FdiStateDisabled = 4'hC
  } fdi_state_e;

  `include "fdi_item.svh"
  `include "fdi_driver.svh"
  `include "fdi_monitor.svh"
  `include "fdi_agent.svh"
endpackage
