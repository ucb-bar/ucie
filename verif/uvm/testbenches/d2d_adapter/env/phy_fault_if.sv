// Faults that the PHY has found on its sideband, with one bit for each kind. A
// bit stays set until the PHY is reset
interface phy_fault_if (input logic clock, input logic reset);
  timeunit 1ns;
  timeprecision 1ps;

  import link_registers_pkg::*;

  logic [SIDEBAND_FAULTS-1:0] raised = 0;
  logic [SIDEBAND_FAULTS-1:0] seen;

  // Set to have the Adapter log an internal error as the reset of the
  // controller arrives
  bit logs_error_at_reset = 0;

  always_ff @(posedge clock)
    if (reset) seen <= 0;
    else seen <= seen | raised;

  task raise(sideband_fault_e fault);
    @(negedge clock);
    raised[fault] = 1;
    @(negedge clock);
    raised[fault] = 0;
  endtask
endinterface
