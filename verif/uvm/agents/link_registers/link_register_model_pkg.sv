// Register model of a UCIe Link, for software on the register bus and for the
// remote on the sideband
package link_register_model_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import register_bus_types_pkg::*;
  import register_bus_agent_pkg::*;
  `include "uvm_macros.svh"

  typedef enum int {
    // Only software changes the field, so a read has to return the last written
    // value
    RegisterOwnerSoftware,

    // Hardware changes the field, or the build of the die sets its value
    RegisterOwnerHardware,

    // Build sets the value after reset, and only software changes it. A
    // checker can take that value from the first read.
    RegisterOwnerBuild
  } register_owner_e;

  // Register blocks that a locator can point to
  typedef enum bit [3:0] {
    RegisterBlockD2dAndPhy     = 4'h0,
    RegisterBlockTest          = 4'h1,
    RegisterBlockAdapterVendor = 4'h2,
    RegisterBlockPhyVendor     = 4'h3
  } register_block_e;

  `include "link_register.svh"
  `include "link_register_model.svh"
  `include "link_register_adapter.svh"
endpackage
