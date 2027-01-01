// Remote's sideband output after its supply. Without power both wires are
// low regardless of the pending data
interface sideband_power_if (
  input logic strobe_in,
  input logic data_in
);
  timeunit 1ns;
  timeprecision 100fs;

  logic is_on = 1;
  wire strobe = strobe_in & is_on;
  wire data = data_in & is_on;
endinterface
