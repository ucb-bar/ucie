// Interface on which the Adapter passes an access to the registers. It isn't an
// interface of the spec
interface register_target_if (input logic clock, input logic reset);
  timeunit 1ns;
  timeprecision 1ps;

  import adapter_register_types_pkg::*;

  wire logic request_valid;
  wire logic request_ready;
  wire target_request_s request;
  wire logic response_valid;
  wire logic response_ready;
  wire target_response_s response;

  clocking driver_cb @(posedge clock);
    default input #1step output #0;
    input reset, request_valid, request, response_ready;
    inout request_ready, response_valid;
    output response;
  endclocking

  clocking monitor_cb @(posedge clock);
    default input #1step;
    input reset, request_valid, request_ready, request;
    input response_valid, response_ready, response;
  endclocking
endinterface
