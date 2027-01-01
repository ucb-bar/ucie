// Models the training state of the PHY as its status shows it. It follows RDI,
// and passes through the states that RDI doesn't show in the order of the spec
module training_state_model (
  input logic clock,
  input logic reset,
  input logic [3:0] rdi_state,
  input logic is_recentering,
  input logic is_present,
  input logic [2:0] width,
  input logic gives_up,
  input logic holds_state,
  input link_registers_pkg::main_state_e held_state,
  input logic request_has_changed,
  input link_registers_pkg::linkspeed_e linkspeed,
  output logic request_is_tried,
  input link_registers_pkg::retrain_entry_e retrain_entry,
  input logic register_is_written,
  input logic remote_shows_both,
  output logic [2:0] first_width,
  output link_registers_pkg::training_report_s report,
  output logic has_parameters,
  output link_registers_pkg::unshown_parameters_s unshown,
  output logic [4:0] detailed_state,
  output link_registers_pkg::main_state_e main_state
);
  timeunit 1ns;
  timeprecision 1ps;

  import layer_types_pkg::*;
  import link_registers_pkg::*;

  // Codes of the PHY's error log. Two of the states have several steps
  localparam logic [4:0] DETAILED_RESET = 5'h00;
  localparam logic [4:0] DETAILED_SBINIT = 5'h01;
  localparam logic [4:0] MBINIT_FIRST = 5'h02;
  localparam logic [4:0] MBINIT_LAST = 5'h07;
  localparam logic [4:0] MBTRAIN_FIRST = 5'h08;
  localparam logic [4:0] MBTRAIN_AFTER_RETRAIN = 5'h0b;
  localparam logic [4:0] MBTRAIN_LAST = 5'h13;
  localparam logic [4:0] DETAILED_RETRAIN = 5'h15;
  localparam logic [4:0] DETAILED_LINKINIT = 5'h16;
  localparam logic [4:0] DETAILED_ACTIVE = 5'h17;
  localparam logic [4:0] DETAILED_TRAINERROR = 5'h18;

  // Short enough that RDI never has to wait for one of them
  localparam int unsigned STATE_CLOCKS_MOST = 40;
  localparam int unsigned STEP_CLOCKS_MOST = 8;

  main_state_e state;
  main_state_e next_state;
  int unsigned clocks_left;
  int unsigned step_clocks_left;

  assign main_state = state;

  // Result of a request in LINKSPEED, once in each Retrain cycle
  localparam int unsigned ERRORS_PERCENT = 30;
  logic is_retrain_cycle;
  logic has_errors;
  wire compares = state == MainStateMbTrain && detailed_state == MBTRAIN_LAST &&
                  step_clocks_left == 0 && is_retrain_cycle &&
                  (linkspeed != LinkSpeedWithWrite || register_is_written);
  wire retrains_again = compares && !has_errors && request_has_changed &&
                        is_recentering;

  // No request is tried in a training that is abandoned
  assign request_is_tried = compares && !has_errors && !request_has_changed &&
                            next_state != MainStateTrainError;

  always_ff @(posedge clock)
    if (reset || state inside {MainStateReset, MainStateTrainError, MainStateActive})
      is_retrain_cycle <= 0;
    else if (state == MainStatePhyRetrain) is_retrain_cycle <= 1;
    else if (compares) is_retrain_cycle <= 0;

  logic was_written;
  always_ff @(posedge clock) was_written <= register_is_written;
  wire may_retrain =
      retrain_entry == RetrainEntryAtOnce ||
      retrain_entry == RetrainEntryWithWrite && register_is_written ||
      retrain_entry == RetrainEntryAfterWrite && was_written;

  // Random for each cycle
  always_ff @(posedge clock)
    if (state == MainStatePhyRetrain)
      case (linkspeed)
        LinkSpeedWorks, LinkSpeedWithWrite: has_errors <= 0;
        LinkSpeedHasErrors: has_errors <= 1;
        default: has_errors <= $urandom_range(99) < ERRORS_PERCENT;
      endcase

  // Test may keep the PHY in one state for a long time
  wire stays = holds_state && state == held_state;

  // LinkReset and Disabled take the link down like an error. The PHY stays in
  // TRAINERROR as long as RDI is in LinkError
  always_comb begin
    next_state = state;
    case (state)
      MainStateReset:
        if (rdi_state == StatusLinkError) next_state = MainStateTrainError;
        else if (is_recentering || is_present) next_state = MainStateSbInit;
      MainStateSbInit: if (clocks_left == 0 && !stays) next_state = MainStateMbInit;
      MainStateMbInit: if (clocks_left == 0 && !stays) next_state = MainStateMbTrain;
      MainStateMbTrain:
        if (retrains_again) next_state = MainStatePhyRetrain;
        else if (is_present &&
                 !(rdi_state == StatusRetrain && is_recentering))
          next_state = MainStateLinkInit;
      MainStateLinkInit: if (is_active(rdi_state)) next_state = MainStateActive;
      MainStateActive:
        if (rdi_state == StatusRetrain && may_retrain)
          next_state = MainStatePhyRetrain;
      MainStatePhyRetrain: if (clocks_left == 0 && !stays) next_state = MainStateMbTrain;
      default:
        if (rdi_state != StatusLinkError && clocks_left == 0)
          next_state = MainStateReset;
    endcase
    if (state != MainStateReset && is_link_down(rdi_state) &&
        rdi_state != StatusReset && state != MainStateTrainError)
      next_state = MainStateTrainError;
    if (gives_up && state != MainStateReset) next_state = MainStateTrainError;
  end

  // Model skips the remaining time of a state once RDI is ahead of it
  function automatic bit is_behind();
    return state inside {MainStateSbInit, MainStateMbInit} && is_present ||
           state == MainStatePhyRetrain && !is_recentering;
  endfunction

  always_ff @(posedge clock)
    if (reset) begin
      state <= MainStateReset;
      clocks_left <= 0;
    end else begin
      state <= next_state;
      if (next_state != state)
        clocks_left <= $urandom_range(STATE_CLOCKS_MOST);
      else if (is_behind()) clocks_left <= 0;
      else if (clocks_left != 0) clocks_left <= clocks_left - 1;
    end

  // Retrain may end with fewer Lanes, and then this value still shows the
  // width at the start
  bit was_up;
  wire is_up = is_active(rdi_state) || rdi_state == StatusRetrain;
  always_ff @(posedge clock)
    if (reset) was_up <= 0;
    else was_up <= is_up;
  always_latch if (!was_up) first_width = width;

  // Set at the end of the parameter exchange until the PHY starts again. The
  // exchanged values stay on the pins until the next exchange
  wire ends_exchange = state == MainStateMbInit && next_state == MainStateMbTrain;
  always_ff @(posedge clock)
    if (reset || state == MainStateReset) has_parameters <= 0;
    else if (ends_exchange) has_parameters <= 1;

  // No register shows these, so their values must not change any register
  always_ff @(posedge clock)
    if (reset) unshown <= '0;
    else if (ends_exchange) unshown <= $bits(unshown)'($urandom());

  // After a failure the Lane order returns to the last working one, and the
  // width returns to all Lanes, at any time before the next training
  localparam int unsigned AT_ONCE_PERCENT = 40;
  localparam int unsigned KEPT_CLOCKS_MOST = 60;
  logic last_reversal;
  int unsigned order_clocks_left;
  int unsigned width_clocks_left;
  wire fails = next_state == MainStateTrainError && state != MainStateTrainError;

  function automatic int unsigned draw_kept_clocks();
    if ($urandom_range(99) < AT_ONCE_PERCENT) return 0;
    return $urandom_range(KEPT_CLOCKS_MOST, 1);
  endfunction

  always_ff @(posedge clock)
    if (reset) begin
      report <= '0;
      last_reversal <= 0;
      order_clocks_left <= 0;
      width_clocks_left <= 0;
    end else if (ends_exchange) begin
      automatic training_report_s found = $bits(report)'($urandom());
      if (remote_shows_both) begin
        found.remote_is_free_running = 1;
        found.remote_wants_quadrature = 1;
      end
      report <= found;
    end
    else if (fails) begin
      automatic int unsigned order_clocks = draw_kept_clocks();
      automatic int unsigned width_clocks = draw_kept_clocks();
      if (order_clocks == 0) report.is_reversed <= last_reversal;
      if (width_clocks == 0) report.is_degraded <= 0;
      order_clocks_left <= order_clocks;
      width_clocks_left <= width_clocks;
    end else begin
      if (state == MainStateActive) last_reversal <= report.is_reversed;
      if (order_clocks_left != 0) order_clocks_left <= order_clocks_left - 1;
      if (width_clocks_left != 0) width_clocks_left <= width_clocks_left - 1;
      if (order_clocks_left == 1) report.is_reversed <= last_reversal;
      if (width_clocks_left == 1 || state == MainStateSbInit)
        report.is_degraded <= 0;
    end

  function automatic logic [4:0] first_step(main_state_e entered,
                                            main_state_e from);
    case (entered)
      MainStateReset:   return DETAILED_RESET;
      MainStateSbInit:  return DETAILED_SBINIT;
      MainStateMbInit:  return MBINIT_FIRST;
      MainStateMbTrain: return from == MainStatePhyRetrain ? MBTRAIN_AFTER_RETRAIN
                                               : MBTRAIN_FIRST;
      MainStateLinkInit:   return DETAILED_LINKINIT;
      MainStateActive:     return DETAILED_ACTIVE;
      MainStatePhyRetrain: return DETAILED_RETRAIN;
      default:             return DETAILED_TRAINERROR;
    endcase
  endfunction

  function automatic bit has_next_step();
    return state == MainStateMbInit && detailed_state != MBINIT_LAST ||
           state == MainStateMbTrain && detailed_state != MBTRAIN_LAST;
  endfunction

  always_ff @(posedge clock)
    if (reset) begin
      detailed_state <= DETAILED_RESET;
      step_clocks_left <= 0;
    end else if (next_state != state) begin
      detailed_state <= first_step(next_state, state);
      step_clocks_left <= $urandom_range(STEP_CLOCKS_MOST);
    end else if (step_clocks_left != 0)
      step_clocks_left <= step_clocks_left - 1;
    else if (has_next_step()) begin
      detailed_state <= detailed_state + 1;
      step_clocks_left <= $urandom_range(STEP_CLOCKS_MOST);
    end
endmodule
