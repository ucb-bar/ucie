// Interface to the registers beside the Adapter. It isn't an interface of the
// spec
interface adapter_register_if (input logic clock, input logic reset);
  timeunit 1ns;
  timeprecision 1ps;

  import adapter_register_types_pkg::*;

  wire adapter_settings_s settings;
  wire adapter_reports_s reports;

  clocking driver_cb @(posedge clock);
    default input #1step output #0;
    input reset;
    output settings;
  endclocking

  // Clocking block for a model of the Adapter
  clocking adapter_cb @(posedge clock);
    default input #1step output #0;
    input reset, settings;
    output reports;
  endclocking

  clocking monitor_cb @(posedge clock);
    default input #1step;
    input reset, settings, reports;
  endclocking
endinterface
