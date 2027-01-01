// Fields of the spec registers that control the PHY, as the PHY gets them. In
// each word they have the position that they have in the register
interface phy_setting_if (input logic clock);
  timeunit 1ns;
  timeprecision 1ps;

  import link_registers_pkg::*;

  setting_words_t given;
  logic compares_all_lanes;

  // Driven by the design. A test can plant a fault between the design and the
  // PHY
  setting_words_t given_driven;
  setting_words_t given_flip = '0;
  setting_words_t given_high = '0;
  logic compares_all_lanes_high = 0;
  logic compares_all_lanes_driven;
  logic swaps_reports = 0;
  always_comb begin
    given = given_driven ^ given_flip | given_high;
    if (swaps_reports)
      {given[SettingWordReport][16], given[SettingWordReport][18]} =
          {given_driven[SettingWordReport][18], given_driven[SettingWordReport][16]};
  end
  assign compares_all_lanes = compares_all_lanes_driven |
                              compares_all_lanes_high;

  // Report of a correctable error to the Protocol Layer, after its enable
  logic reports_correctable;

  // PHY has paused for software to inspect the training, until it is
  // requested to continue
  logic is_paused = 0;
  logic resume_done;
  logic resume_request;
  logic resume_driven;
  logic done_pulse = 0;

  // If set, the PHY continues without the test. It accepts the request in the
  // clock in which it is paused and receives it, and the pause ends with that
  // clock
  bit goes_on_when_told = 0;
  assign resume_done = done_pulse |
                       goes_on_when_told & is_paused & resume_request;

  always @(posedge clock)
    if (goes_on_when_told && resume_done === 1) is_paused <= 0;

  logic resume_low = 0;
  logic resume_high = 0;
  assign resume_request = resume_driven & !resume_low | resume_high;

  // Data rate of the link, and which of the two Receivers is terminated
  logic [2:0] speed;
  terminations_s terminated;
  terminations_s terminated_driven;
  terminations_s terminated_flip = '0;
  assign terminated = terminated_driven ^ terminated_flip;
  realtime speed_changed_at = 0;

  always @(speed) speed_changed_at = $realtime;

  // Lanes that the training found to be working
  logic [15:0] lanes_found = 0;
  logic lanes_change = 0;

  // Choices that the chip makes with its own pins, and their values at the PHY.
  // These are power good, the retries and whether the clock repair is skipped
  logic [11:0] chosen_by_chip = 12'h800;
  logic [11:0] choice_given;
  logic [11:0] choice_driven;
  logic [11:0] choice_flip = 0;
  assign choice_given = choice_driven ^ choice_flip;

  // Time of the last change of one of them
  realtime changed_at = 0;

  task finish_pause();
    @(negedge clock);
    is_paused = 0;
    done_pulse = 1;
    @(negedge clock);
    done_pulse = 0;
  endtask

  task start_pause();
    @(posedge clock);
    is_paused <= 1;
  endtask

  // Message of the remote lets the training continue as well
  realtime remote_ended_at = -1;

  task end_pause_by_remote();
    @(posedge clock);
    if (is_paused) remote_ended_at = $realtime;
    is_paused <= 0;
  endtask

  task report_lanes(logic [15:0] lanes);
    @(negedge clock);
    lanes_found = lanes;
    lanes_change = 1;
    @(negedge clock);
    lanes_change = 0;
  endtask

  always @(given) changed_at = $realtime;
endinterface
