// Whole words at the chip side of a controller. The TileLink side leaves most
// bits of a word at zero, so an agent replaces it to toggle all of them.
package word_agent_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  parameter int WORD_BITS = 512;

  // Bits of a word on one Lane, which is also the number of Valid bits
  parameter int LANE_BITS = 32;

  `include "word_item.svh"
  `include "word_driver.svh"
  `include "word_monitor.svh"
  `include "word_agent.svh"
endpackage
