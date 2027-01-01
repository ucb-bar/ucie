// Register bus of the software, a TileLink port. Responses keep the order
// of the requests.
interface register_bus_if (input logic clock, input logic reset);
  timeunit 1ns;
  timeprecision 1ps;

  import register_bus_types_pkg::*;

  wire a_valid;
  wire a_ready;
  wire register_bus_request_s a;
  wire d_valid;
  wire d_ready;
  wire register_bus_response_s d;

  clocking driver_cb @(posedge clock);
    default input #1step output #0;
    input reset, a_ready, d_valid, d;
    output a_valid, a, d_ready;
  endclocking

  clocking monitor_cb @(posedge clock);
    default input #1step;
    input reset, a_valid, a_ready, a, d_valid, d_ready, d;
  endclocking
endinterface
