// Controller's pins for the rate and the clock switch of its PHY. The agent
// can replace the PHY there, because another PHY may respond much later than
// the one in this design
package phy_port_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  `include "phy_port_cfg.svh"
  `include "phy_answer_item.svh"
  `include "phy_answers_seq.svh"
  `include "rate_change_item.svh"
  `include "phy_port_driver.svh"
  `include "phy_port_monitor.svh"
  `include "phy_port_agent.svh"
endpackage
