// Pins above the Protocol Layer. Words to send use the transmit clock,
// received words use the receive clock, and all other pins use the main clock.
interface protocol_user_if (
  input logic clock,
  input logic reset,
  input wire transmit_clock,
  input wire receive_clock,

  // FDI state, because the status above the block follows one clock later
  input wire [3:0] fdi_state
);
  timeunit 1ns;
  timeprecision 1ps;

  import protocol_user_types_pkg::*;

  wire user_requests_t requests;
  wire report_enables_s enables;
  wire user_status_s status;

  wire word_valid;
  wire word_ready;
  wire word_t word;
  wire received_valid;
  wire word_t received_word;

  // All pins in one struct, for passive components
  user_pins_s pins;

  always_comb begin
    pins.requests = requests;
    pins.enables = enables;
    pins.status = status;
    pins.word_valid = word_valid;
    pins.word_ready = word_ready;
    pins.received_valid = received_valid;
  end

  clocking driver_cb @(posedge clock);
    default input #1step output #0;
    input reset;
    output requests, enables;
  endclocking

  clocking transmit_driver_cb @(posedge transmit_clock);
    default input #1step output #0;
    input reset, word_ready, fdi_state;
    output word_valid, word;
  endclocking

  clocking monitor_cb @(posedge clock);
    default input #1step;
    input reset, pins;
  endclocking

  clocking monitor_transmit_cb @(posedge transmit_clock);
    default input #1step;
    input reset, pins, word, fdi_state;
  endclocking

  clocking monitor_receive_cb @(posedge receive_clock);
    default input #1step;
    input reset, pins, received_word;
  endclocking
endinterface
