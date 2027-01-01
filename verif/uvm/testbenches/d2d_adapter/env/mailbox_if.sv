// Interface on which the mailbox registers pass an access for the remote to the
// Adapter. It isn't an interface of the spec
interface mailbox_if (
  input logic clock,
  input logic reset,
  input logic link_reset
);
  timeunit 1ns;
  timeprecision 1ps;

  import adapter_register_types_pkg::*;

  wire logic request_valid;
  wire logic request_ready;
  wire mailbox_request_s request;
  wire logic result_valid;
  wire logic result_ready;
  wire mailbox_result_s result;

  clocking driver_cb @(posedge clock);
    default input #1step output #0;
    input reset, link_reset, request_ready, result_valid, result;
    inout request_valid, result_ready;
    output request;
  endclocking

  clocking monitor_cb @(posedge clock);
    default input #1step;
    input reset, link_reset, request_valid, request_ready, request;
    input result_valid, result_ready, result;
  endclocking
endinterface
