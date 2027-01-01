// One direction of the sideband with whole packets, for a block above the
// serializer. The header is the lower half.
interface sideband_parallel_if (input logic clock, input logic reset);
  timeunit 1ns;
  timeprecision 1ps;

  wire         valid;
  wire         ready;
  wire [127:0] packet;

  clocking sender_cb @(posedge clock);
    default input #1step output #0;
    output valid, packet;
    input ready;
  endclocking

  clocking receiver_cb @(posedge clock);
    default input #1step output #0;
    output ready;
    input valid, packet;
  endclocking

  clocking monitor_cb @(posedge clock);
    default input #1step;
    input valid, ready, packet, reset;
  endclocking
endinterface
