// One direction of the serial sideband. The strobe only toggles with data, and
// both wires are low otherwise.
interface sideband_serial_if (input logic unit_clock);
  timeunit 1ns;
  timeprecision 1ps;

  wire strobe;
  wire data;

  logic drives = 0;
  logic strobe_enable = 0;
  logic data_out = 0;

  // Enable changes while the clock is low, so the gated strobe has no
  // glitch
  assign strobe = drives ? (unit_clock & strobe_enable) : 1'bz;
  assign data = drives ? data_out : 1'bz;

  clocking data_cb @(posedge unit_clock);
    output data_out;
  endclocking

  clocking strobe_cb @(negedge unit_clock);
    output strobe_enable;
  endclocking
endinterface
