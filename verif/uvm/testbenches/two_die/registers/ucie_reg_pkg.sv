// Register model of one die. The map is read from a table that the elaborator
// writes, so it always matches the design.
package ucie_reg_pkg;
  import uvm_pkg::*;
  import ucie_regmap_pkg::*;
  `include "uvm_macros.svh"

  parameter int UCIE_WORD_BITS  = 64;
  parameter int UCIE_WORD_BYTES = UCIE_WORD_BITS / 8;

  // Base address of the die on its register port
  parameter bit [31:0] UCIE_REG_BASE = 32'h20_0000;

  `include "ucie_reg_word.svh"
  `include "ucie_reg_block.svh"
endpackage
