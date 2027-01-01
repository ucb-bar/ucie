// Interrupts of the register block, one bit for each of interrupt_e
interface interrupt_if (input logic clock);
  timeunit 1ns;
  timeprecision 1ps;

  import link_registers_pkg::*;

  logic [INTERRUPTS-1:0] level;

  // Driven by the design. A test can plant a fault behind it
  logic [INTERRUPTS-1:0] driven;
  logic [INTERRUPTS-1:0] stuck_low = '0;
  logic [INTERRUPTS-1:0] stuck_high = '0;
  assign level = driven & ~stuck_low | stuck_high;
endinterface
