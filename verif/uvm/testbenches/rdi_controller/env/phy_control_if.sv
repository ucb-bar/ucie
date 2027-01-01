// Signals between the RDI controller and the rest of the PHY. This isn't an
// interface of the spec
interface phy_control_if (input logic clock, input logic reset,
                          input logic clock_requested,
                          input logic clock_granted,
                          input logic clock_acknowledged,
                          input logic ready_gate,
                          input logic receiver_hold,
                          input logic down_move_pending,
                          input logic [3:0] rdi_status);
  timeunit 1ns;
  timeprecision 1ps;

  logic [3:0] ltsm_state;
  logic       internal_link_error;
  logic       internal_retrain_request;
  logic       internal_reset;
  logic       is_recentering;
  logic       config_traffic_waiting;
  logic       sideband_is_down;
  logic       is_bringing_up_rdi;
  logic       training_timeout;
  logic       handshake_times_out;

  // Transmitter gate for `pl_trdy`, its return signal, and the receiver's
  // response to a hold
  logic       transmitter_open;
  logic       ready_echo;
  logic       receiver_shut;

  // Number of PHY messages accepted by the sideband queue, and number of those
  // whose last bit has left the die
  logic [2:0] words_taken = 0;
  logic [2:0] words_left = 0;

  // Queue holds an Rsp.Active of the block
  logic       answer_waits = 0;

  // Training goes down while RDI is still up. Only for a test of this case
  logic       leaves_link_up = 0;

  // Requests LinkError in TRAINERROR as long as RDI is up
  logic       fails_with_link;
  wire        link_error_asked = internal_link_error | fails_with_link;

  // Outputs of the block to the rest of the PHY
  logic       clocks_ungated;
  logic       config_may_pass;
  logic       linkerror_request_seen;
  logic       only_remote_failed;
  logic       live_timeout;
  logic       adapter_timeout;
  logic       stall_told;
  logic       drains_adapter;

  // Receive queue of the chip is reset and the receiver must close
  logic       receiver_drops;
  logic       receiver_holds;

  // Training starts no message, as a response to the remote is due
  logic       holds_training;

  // PHY registers that software may write at any time
  logic [23:0] linkerror_minimum;
  logic [23:0] handshake_timeout;

  // Selects the reset pins of the next reset, power-on or domain
  logic [1:0] reset_pins = '1;

  clocking driver_cb @(posedge clock);
    default input #1step output #0;
    input reset, clock_requested, clock_granted, clock_acknowledged,
          ready_gate, receiver_hold, handshake_times_out,
          down_move_pending, rdi_status;
    output ltsm_state, internal_link_error, internal_retrain_request,
           internal_reset, is_recentering, config_traffic_waiting,
           sideband_is_down, is_bringing_up_rdi, training_timeout,
           transmitter_open, ready_echo, receiver_shut, linkerror_minimum,
           handshake_timeout, reset_pins;
  endclocking

  clocking monitor_cb @(posedge clock);
    default input #1step;
    input ltsm_state, is_bringing_up_rdi, rdi_status,
          reset, clock_requested, clock_acknowledged, internal_link_error,
          config_traffic_waiting, training_timeout, handshake_times_out,
          clocks_ungated, config_may_pass, linkerror_request_seen,
          only_remote_failed, live_timeout, adapter_timeout, drains_adapter,
          link_error_asked, receiver_drops, receiver_holds,
          stall_told;
  endclocking
endinterface
