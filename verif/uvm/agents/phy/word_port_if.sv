// Words between the controller and its PHY, with the two word clocks
interface word_port_if (
  // Current rate of the PHY, and whether it samples with the local clock
  input logic [3:0] rate,
  input logic uses_local_clock,

  // Controller's request for the local clock, which precedes the switch
  input logic requests_local_clock
);
  timeunit 1ns;
  timeprecision 100fs;

  import mainband_pkg::*;

  logic transmit_clock = 0;
  logic receive_clock = 0;

  // Bit i of a word is UI i
  wire [DATA_LANES-1:0][WORD_UI-1:0] transmit_data;
  wire [WORD_UI-1:0] transmit_valid;
  wire [WORD_UI-1:0] transmit_track;
  wire [WORD_UI-1:0] transmit_clock_p;
  wire [WORD_UI-1:0] transmit_clock_n;

  wire [DATA_LANES-1:0] transmit_data_enable;
  wire transmit_valid_enable;
  wire transmit_track_enable;
  wire transmit_clock_enable;

  wire [DATA_LANES-1:0] receive_data_enable;
  wire receive_valid_enable;
  wire receive_track_enable;
  wire receive_clock_enable;

  logic [DATA_LANES-1:0][WORD_UI-1:0] receive_data = '0;
  logic [WORD_UI-1:0] receive_valid = '0;
  logic [WORD_UI-1:0] receive_track = '0;
  logic [WORD_UI-1:0] receive_clock_p = '0;
  logic [WORD_UI-1:0] receive_clock_n = '0;

  clocking transmit_cb @(posedge transmit_clock);
    default input #1step;
    input transmit_data, transmit_valid, transmit_track, transmit_clock_p,
          transmit_clock_n, transmit_data_enable, transmit_valid_enable,
          transmit_track_enable, transmit_clock_enable;
  endclocking

  clocking receive_cb @(posedge receive_clock);
    default input #1step;
    input receive_data, receive_valid, receive_track, receive_clock_p,
          receive_clock_n;
  endclocking
endinterface
