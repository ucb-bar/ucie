// Training state of the PHY with its results and errors, as the register block
// receives them
interface training_state_if (input logic clock, input logic reset);
  timeunit 1ns;
  timeprecision 1ps;

  import link_registers_pkg::*;

  main_state_e state;
  logic [4:0] detailed_state;
  training_report_s report;

  // Values from the exchange of the two sides are valid
  logic has_parameters;
  unshown_parameters_s unshown;

  // Width at the end of the training from Reset
  logic [2:0] first_width;

  // Speed and width on RDI
  layer_types_pkg::link_speed_s speed;

  // Source of the next width change. If software requested it, on this die or
  // the remote, the width follows from the retrain encoding
  bit next_width_is_asked = 0;

  // Whether the present width was requested, and the number of widths that the
  // PHY chose on its own
  logic width_is_asked = 0;
  int unsigned own_widths = 0;

  always @(speed.width)
    if (state !== MainStateReset) begin
      width_is_asked = next_width_is_asked;
      if (!next_width_is_asked) own_widths++;
      next_width_is_asked = 0;
    end

  always @(state)
    if (state === MainStateReset) begin
      width_is_asked = 0;
      next_width_is_asked = 0;
    end

  // Value that the registers receive. A test can plant a fault here
  asked_fault_e asked_fault = AskedFaultAsItIs;
  logic asked_at_start = 0;
  logic shown_as_asked;

  always @(posedge clock)
    if (state === MainStateReset || state === MainStateActive)
      asked_at_start <= width_is_asked;

  always_comb
    case (asked_fault)
      AskedFaultNever:     shown_as_asked = 0;
      AskedFaultInverted:  shown_as_asked = !width_is_asked;
      AskedFaultFromStart: shown_as_asked = asked_at_start;
      default:             shown_as_asked = width_is_asked;
    endcase

  // Software requests a training of the PHY
  logic start_request;

  // Requests to the Protocol Layer from the same register
  logic wants_active;
  logic wants_retrain;
  realtime wants_changed_at = 0;

  always @(wants_active, wants_retrain) wants_changed_at = $realtime;

  // Tells the PHY that an error it reported is in the log for software
  logic remote_error_is_logged;

  // Results of the settings in the PHY
  logic is_terminated;
  logic is_equalized;

  // Request to the PHY for a repair or a test of a Lane at runtime
  logic link_test_is_busy;
  logic link_test_has_changed;

  // Driven by the design. A test can plant a fault between the design and the
  // PHY
  logic busy_driven;
  logic change_driven;
  logic busy_low = 0;
  logic change_flip = 0;
  assign link_test_is_busy = busy_driven & !busy_low;
  assign link_test_has_changed = change_driven ^ change_flip;

  // If LINKSPEED finds no change it reports that the request was tried, and
  // otherwise it retrains again. With errors it does neither
  logic link_test_is_done;
  linkspeed_e linkspeed = LinkSpeedAny;
  retrain_entry_e retrain_entry = RetrainEntryAtOnce;

  // Remote advertises both of its clock modes at the next exchange
  bit remote_shows_both = 0;

  // High for one clock. The training is abandoned in whatever state it is
  logic gives_up = 0;

  // Keeps the PHY in one of its states until a test has checked it
  logic holds_state = 0;
  main_state_e held_state = MainStateReset;

  // Events of one clock each
  logic handshake_times_out = 0;
  logic remote_wants_error = 0;
  logic sideband_has_fault = 0;

  // State that timed out reports this until the training is abandoned. The
  // fatal error holds until RDI has left LinkError
  logic state_has_timed_out = 0;
  logic training_is_fatal = 0;

  // High with the fatal error if the timeout of a state is its cause
  logic timeout_is_fatal = 0;

  task automatic pulse(ref logic event_pin);
    @(negedge clock);
    event_pin = 1;
    @(negedge clock);
    event_pin = 0;
  endtask

  task time_out(int unsigned clocks_to_fatal);
    @(negedge clock);
    state_has_timed_out = 1;
    repeat (clocks_to_fatal) @(negedge clock);
    training_is_fatal = 1;
    timeout_is_fatal = 1;
    @(negedge clock);
    state_has_timed_out = 0;
  endtask

  // PHY tries again, and RDI doesn't show it
  task fail_state(main_state_e failing);
    wait (state === failing);
    @(negedge clock);
    state_has_timed_out = 1;
    gives_up = 1;
    @(negedge clock);
    state_has_timed_out = 0;
    gives_up = 0;
  endtask

  // Stays in TRAINERROR as long as the caller holds gives_up, whatever RDI
  // shows in the meantime
  task fail_and_stay();
    @(negedge clock);
    gives_up = 1;
    wait (state === MainStateTrainError);
  endtask

  task end_failure();
    @(negedge clock);
    gives_up = 0;
  endtask

  // Training restarts, so no error was fatal
  task time_out_and_retry(int unsigned clocks);
    @(negedge clock);
    state_has_timed_out = 1;
    repeat (clocks) @(negedge clock);
    state_has_timed_out = 0;
  endtask

  task fail_without_timeout();
    @(negedge clock);
    training_is_fatal = 1;
  endtask

  task end_fatal_error();
    @(negedge clock);
    training_is_fatal = 0;
    timeout_is_fatal = 0;
    @(negedge clock);
  endtask
endinterface
