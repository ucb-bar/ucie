// Values that the register block gives the PHY for its first exchange
interface phy_parameter_if (input logic clock);
  timeunit 1ns;
  timeprecision 1ps;

  import link_registers_pkg::*;

  logic valid;
  logic [VOLTAGE_SWING_BITS-1:0] voltage_swing;
  logic [3:0] data_rate;
  logic clock_mode;
  logic clock_phase;
  logic recalibration;
  logic is_half_module;
  logic has_sideband_features;
  logic [1:0] module_number;

  // Driven by the design. A test can plant a fault between the design and the
  // PHY
  sent_parameters_s driven;
  sent_parameters_s flip = '0;
  assign {voltage_swing, data_rate, clock_mode, clock_phase, recalibration,
          is_half_module, has_sideband_features, module_number} = driven ^ flip;
endinterface
