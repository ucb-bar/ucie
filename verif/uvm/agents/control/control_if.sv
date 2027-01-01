// Control inputs that software and the tuner drive, and the status they read
interface control_if (
  input logic clock,
  input logic reset
);
  timeunit 1ns;
  timeprecision 100fs;

  import training_types_pkg::*;
  import mainband_pkg::*;

  // Set before the reset ends and held after it
  logic power_good = 1;

  // Whether the PHY transmits the controller's words or those of its test logic
  logic phy_is_local = 1;
  phy_parameters_s local_parameters = '0;
  logic [23:0] state_timeout = '1;
  logic [23:0] handshake_timeout = '1;
  logic [23:0] reset_minimum = '0;
  logic [23:0] linkerror_minimum = '0;
  lane_map_e target_width = LaneMapAll;
  lane_set_t masked_lanes = '0;
  logic skips_clock_check = 0;
  logic lifts_rate_cap = 1;
  logic is_remote_terminated = 0;
  logic is_receiver_terminated = 0;
  logic parks_clock_low = 0;

  // Minimum number of clock words after a burst. 0 selects the spec's minimum
  logic [4:0] postamble_words = 0;

  // Maximum number of transmit words in flight in the PHY
  logic [3:0] words_sent_most = '0;
  logic [3:0] words_held_most = '0;
  logic requests_equalizer = 0;
  wire has_equalizer;
  wire has_termination;

  logic starts_training = 0;

  // Where the training stops for software
  logic [2:0] pause_place = '0;
  wire is_paused;
  wire has_resumed;

  // Bit that resumes a paused training. The register drops a write of 1 outside
  // of a pause, and the pause clears the bit when it ends
  logic writes_resume = 0;
  logic is_resume_held = 0;
  wire resumes_training = is_resume_held && is_paused === 1;
  always @(posedge clock)
    if (reset !== 0 || is_paused !== 1 || has_resumed === 1)
      is_resume_held <= 0;
    else if (writes_resume) is_resume_held <= 1;

  // Maximum number of automatic retries after a failed training
  logic [9:0] retry_amount = '0;

  // Training Setup registers, and the bit that overrides each step's own
  // settings with them
  logic overrides_tests = 0;
  logic setup_sends_lane_id = 0;
  logic setup_is_burst_mode = 0;
  logic [15:0] setup_burst_ui = '0;
  logic [15:0] setup_idle_ui = '0;
  logic [15:0] setup_iterations = '0;

  logic setup_is_aggregate = 0;
  logic [15:0] setup_error_threshold = '0;

  // Wrong UI that a Lane may have in the tests of the steps
  logic [15:0] lane_error_threshold = '0;

  logic has_runtime_change = 0;
  logic is_runtime_test_busy = 0;
  logic requests_repair = 0;
  logic [6:0] repair_lane = '0;
  logic injects_fault = 0;
  wire ends_runtime_test;

  logic recal_enable = 0;
  logic recal_start = 0;
  logic recal_finish = 0;
  logic recal_adjust = 0;
  logic [ADJUSTMENT_BITS-1:0] recal_adjustment = '0;

  wire [3:0] link_state;
  wire [4:0] training_step;
  wire has_timed_out;
  wire has_fatal_error;

  // Received sideband packet ends the link, because its parity is wrong or
  // its route is undefined
  wire has_fatal_packet;

  // Packet with wrong parity was received since the last reset
  wire had_parity_error;

  // Sideband packet from the local Adapter or from the remote has undefined
  // identifiers
  wire has_invalid_route_above;
  wire has_invalid_route_below;

  // Sideband message for the PHY was received and not consumed
  wire has_unread_message;

  // Packet of the remote stopped before its last bit
  wire has_cut_packet;

  // Receive queue had no space for a packet of the remote
  wire has_full_queue;

  wire has_negotiated;
  phy_parameters_s negotiated;
  wire [2:0] link_width;
  wire [3:0] rate_select;
  wire is_reversed;
  wire is_degraded;
  wire is_width_requested;
  wire [15:0] receive_lanes;
  wire remote_requests_quarter_rate;

  // For the error logs
  wire remote_requested_linkerror;
  wire drops_received;
  wire transmitters_idle;
  wire receivers_idle;
  wire has_sideband_timeout;
  wire sideband_timeout_event;
  wire failed_by_timeout;
  wire [23:0] time_left;
  wire recal_busy;
  wire recal_is_tracking;
  wire recal_is_adjusting;
  wire [1:0] recal_last_status;
  wire recal_timed_out;

  // Error Log 1, Remote LinkError received. The bit stays set until software
  // clears it, which happens after a random time unless a test clears the bit
  // itself
  localparam int unsigned CLEARED_NS_MOST = 2000;
  bit keeps_error_log;
  logic remote_error_logged = 0;
  logic clears_remote_error = 0;
  always @(posedge clock)
    if (remote_requested_linkerror === 1) remote_error_logged <= 1;
    else if (clears_remote_error) remote_error_logged <= 0;
  always @(posedge remote_error_logged)
    if (!keeps_error_log) begin
      #($urandom_range(CLEARED_NS_MOST) * 1ns);
      clear_remote_error();
    end

  task clear_remote_error();
    @(posedge clock);
    clears_remote_error <= 1;
    @(posedge clock);
    clears_remote_error <= 0;
  endtask

  // Software tuner, through the registers. The choice between it and the
  // hardware tuner takes effect from RESET on
  logic software_tunes = 0;
  logic software_uses_watermark = 0;
  logic [23:0] software_watermark = '0;
  logic software_job_valid = 0;
  logic software_job_is_sweep = 0;
  logic [1:0] software_job_phase = '0;
  logic [4:0] software_job_step = '0;
  logic software_finish = 0;
  logic software_abort = 0;
  logic software_repeat = 0;
  logic software_fail = 0;
  logic software_phase_done = 0;
  logic software_takes_result = 0;
  logic software_calibration_done = 0;
  logic [7:0] software_left_edge = '0;
  logic [7:0] software_right_edge = '0;
  wire remote_view_s software_sees;
  wire software_is_active;
  wire software_job_taken;
  wire software_job_refused;
  wire software_job_busy;
  wire software_waits_for_job;
  wire software_sweep_waits;

  // Design holds its Transmitter or Receiver settings for a running test
  wire software_holds_tx;
  wire software_holds_rx;
  wire software_phase_requested;
  wire software_calibration_requested;
  wire software_result_valid;
  wire software_result_is_remote;
  wire software_result_passes;
  wire [19:0] software_result_lanes;
  wire software_has_overflow;

  // Hardware tuner
  wire remote_view_s tuner_sees;
  wire tuner_is_active;
  wire [4:0] tuner_step;
  wire tuner_job_ready;
  logic tuner_job_valid = 0;
  logic tuner_job_is_sweep = 0;
  logic [1:0] tuner_job_phase = '0;
  logic [4:0] tuner_job_step = '0;
  logic tuner_finish = 1;
  logic tuner_abort = 0;
  logic tuner_repeat = 0;
  logic tuner_fail = 0;
  logic tuner_phase_done = 1;
  logic tuner_calibration_done = 1;
  logic [7:0] tuner_left_edge = '0;
  logic [7:0] tuner_right_edge = '0;
  wire tuner_result_valid;
  wire [19:0] tuner_result_lanes;
  wire tuner_result_passes;
  wire tuner_result_is_remote;
  wire tuner_job_busy;
  wire tuner_waits_for_job;
  wire tuner_refused;

  // Start that was set when a training entered SBINIT has been consumed. The
  // bit stays set during that training and doesn't start another one
  localparam logic [3:0] LINK_IN_SBINIT = 1;
  bit is_start_used;
  logic [3:0] last_link_state;
  always @(posedge clock) begin
    last_link_state <= link_state;
    if (starts_training !== 1) is_start_used <= 0;
    else if (link_state === LINK_IN_SBINIT &&
             last_link_state !== LINK_IN_SBINIT) is_start_used <= 1;
  end
  wire has_new_start = starts_training === 1 && !is_start_used;

  clocking cb @(posedge clock);
    default input #1step output #1;
    inout starts_training, writes_resume, has_runtime_change,
          is_runtime_test_busy,
          requests_repair, repair_lane, injects_fault, recal_enable,
          recal_start, recal_finish,
          recal_adjust, recal_adjustment,
          tuner_job_valid, tuner_job_is_sweep, tuner_job_phase, tuner_job_step,
          tuner_finish, tuner_abort, tuner_repeat, tuner_fail,
          tuner_phase_done, tuner_calibration_done;
    inout software_job_valid, software_job_is_sweep, software_job_phase,
          software_job_step, software_finish, software_abort, software_repeat,
          software_fail, software_phase_done, software_takes_result,
          software_calibration_done;
    input has_new_start, software_is_active,
          software_job_taken, software_job_refused,
          software_job_busy,
          software_waits_for_job, software_sweep_waits, software_phase_requested,
          software_holds_tx, software_holds_rx,
          software_calibration_requested, software_result_valid,
          software_result_is_remote, software_result_passes,
          software_result_lanes, tuner_result_is_remote,
          software_has_overflow, time_left;
    input state_timeout, software_watermark, software_left_edge,
          software_right_edge, tuner_left_edge, tuner_right_edge,
          had_parity_error, has_cut_packet, has_unread_message,
          has_invalid_route_above, has_invalid_route_below;
    input reset, is_paused, has_resumed, ends_runtime_test, link_state,
          training_step, has_timed_out,
          has_fatal_error, failed_by_timeout, sideband_timeout_event,
          has_fatal_packet,
          remote_requested_linkerror, drops_received,
          transmitters_idle, receivers_idle,
          has_negotiated, negotiated, link_width,
          rate_select, is_reversed, is_degraded, is_width_requested,
          tuner_is_active, tuner_step,
          tuner_job_ready,
          tuner_result_valid, tuner_result_lanes, tuner_result_passes,
          tuner_job_busy, tuner_waits_for_job, tuner_refused, recal_busy,
          recal_timed_out,
          recal_is_tracking, recal_is_adjusting, recal_last_status;
  endclocking
endinterface
