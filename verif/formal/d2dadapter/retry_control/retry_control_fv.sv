// Checks the start and the end of a Link with Retry, and how the Adapter reacts
// to a remote that doesn't answer.

module retry_control_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic io_on,
  input logic [23:0] io_regs_drainCycles,
  input logic [9:0] io_regs_ignoreNs,
  input logic [23:0] io_timeoutCycles,
  input logic io_rdiActive,
  input logic io_rdiReset,
  input logic [2:0] io_speed,
  input logic [2:0] io_laneCount,
  input logic io_linkUp,
  input logic io_allShut,
  input logic io_halt,
  input logic io_forDown,
  input logic io_remoteDone,
  input logic io_drains,
  input logic io_drained,
  input logic io_mainband_on,
  input logic io_mainband_clear,
  input logic [7:0] io_mainband_settings_flitTime,
  input logic [11:0] io_mainband_settings_ignoreTime,
  input logic io_mainband_payloadOpen,
  input logic io_mainband_mayStart,
  input logic io_mainband_quiet,
  input logic io_mainband_waitsForAck,
  input logic io_mainband_events_outOfTries,
  input logic io_mainband_events_handshakeFailed,

  // Flit lacks its last word and its clock has stopped
  input logic io_mainband_lostWord,
  input logic io_mainband_events_answered,
  input logic io_busy,
  input logic io_retrain,
  input logic io_ackTimeout
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  ////////////////
  // Link start //
  ////////////////
  // The sequence numbers restart with each Reset, even a short one, and only
  // while every gate is shut. No gate opens before that.
  logic start_over;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) start_over <= 1'b1;
    else if (io_rdiReset) start_over <= 1'b1;
    else if (io_mainband_clear) start_over <= 1'b0;
  end

  // Gate may open in the first clock in which `io_busy` is low. In Raw Format
  // the sink may open at any time, as no flit has a number there.
  assume_retry_control_gates_stay_shut_while_busy: assume property (
      io_on && io_busy && io_allShut |=> io_allShut || !io_busy || !io_on
  );

  // Gates have the same reset and start shut
  logic begun;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begun <= 1'b0;
    else begun <= 1'b1;
  end

  assume_retry_control_shut_in_reset: assume property (!begun |-> io_allShut);

  assert_retry_control_gates_shut_during_number_reset: assert property (
      io_mainband_clear && io_on && $past(io_on) |-> io_allShut
  );

  assert_retry_control_busy_until_number_reset: assert property (
    start_over |-> io_busy);

  assert_retry_control_numbers_reset_once_shut: assert property (
      io_allShut && start_over ##1 io_allShut |-> io_mainband_clear
  );

  assert_retry_control_numbers_reset_only_when_due: assert property (
      io_mainband_clear |-> start_over || $past(start_over)
  );

  assert_retry_control_ready_once_shut: assert property (
      (io_allShut && !io_rdiReset) [*5] |-> !io_busy
  );

  //////////////
  // Settings //
  //////////////
  // The PHY uses all of its Lanes, or half or a quarter of them
  localparam int FULL_LANES = 8 * N_BYTES / RATIO;

  // GT/s times ns, in steps of 4 GT/s
  int ns, rate_time, ignore_time, lane_shift;
  assign ns = int'(io_regs_ignoreNs);
  always_comb begin
    case (io_speed)
      3'd0: rate_time = ns << 2;
      3'd1: rate_time = ns << 3;
      3'd2: rate_time = (ns << 3) + (ns << 2);
      3'd3: rate_time = ns << 4;
      3'd4: rate_time = (ns << 4) + (ns << 3);
      3'd5: rate_time = ns << 5;
      3'd6: rate_time = (ns << 5) + (ns << 4);
      default: rate_time = ns << 6;
    endcase

    // Rounded up to the next whole cycle, and limited to the largest value of
    // the counter
    ignore_time = (rate_time + RATIO - 1) >> $clog2(RATIO);
    if (ignore_time > 4095) ignore_time = 4095;
  end

  // 2048 bits of a flit on 4, 8 or 16 Lanes, with RATIO bits a cycle on
  // each
  assign lane_shift = 2 + int'(io_laneCount) + $clog2(RATIO);

  assert_retry_control_flit_time: assert property (
      (4 << io_laneCount) <= FULL_LANES |->
      int'(io_mainband_settings_flitTime) ==
      (lane_shift > 11 ? 1 : 2048 >> lane_shift)
  );

  assert_retry_control_ignore_time: assert property (
      int'(io_mainband_settings_ignoreTime) == ignore_time
  );

  /////////////
  // Payload //
  /////////////
  assert_retry_control_payload_only_with_link_up_and_no_halt: assert property (
      io_mainband_payloadOpen |-> io_linkUp && !io_halt
  );

  assert_retry_control_may_start_only_with_link_up: assert property (
      io_mainband_mayStart == io_linkUp
  );

  ///////////////
  // Last Acks //
  ///////////////
  // The Link goes down in any case, so this wait always ends
  logic [23:0] halted;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) halted <= '0;
    else if (!io_halt) halted <= '0;
    else if (halted != '1) halted <= halted + 1'b1;
  end

  assume_retry_control_drain_time_holds: assume property (
      ##1 io_halt |-> $stable(io_regs_drainCycles)
  );

  assume_retry_control_drain_time: assume property (
    io_regs_drainCycles < 24'hfffff0);

  assert_retry_control_drained_in_time: assert property (
      io_halt && halted > io_regs_drainCycles |-> io_drained
  );

  assert_retry_control_drained_when_quiet: assert property (
      io_halt && io_mainband_quiet ##1 io_halt |-> io_drained
  );

  assert_retry_control_drained_when_link_down: assert property (
      io_halt && (!io_linkUp || !io_forDown || !io_on) ##1 io_halt |->
      io_drained
  );

  // Wait doesn't end before its time
  assert_retry_control_not_drained_early: assert property (
      $rose(io_drained) |->
      $past(io_mainband_quiet || !io_drains) ||
      halted >= $past(io_regs_drainCycles)
  );

  assert_retry_control_stays_drained: assert property (
      io_drained && io_halt |=> io_drained
  );

  // Gate stays open for the Acks of this side until the remote is done too
  assert_retry_control_drain_only_before_link_down: assert property (
      io_drains |-> io_on && io_halt && io_forDown && io_linkUp
  );

  assert_retry_control_drain_continues_until_remote_done: assert property (
      io_drains && !io_remoteDone ##1 io_halt && io_forDown && io_linkUp &&
      io_on |-> io_drains
  );

  assert_retry_control_drain_ends_when_remote_done: assert property (
      io_drained && io_remoteDone && io_halt ##1 io_halt |-> !io_drains
  );

  assert_retry_control_no_second_drain_in_one_halt: assert property (
      $fell(io_drains) && io_halt |=> !io_drains || !$past(io_halt)
  );

  /////////////////////////
  // Retrain and timeout //
  /////////////////////////
  wire gives_up = io_mainband_events_outOfTries ||
    io_mainband_events_handshakeFailed || io_mainband_lostWord;

  assert_retry_control_retrain_held_until_rdi_leaves_active: assert property (
      ##1 io_retrain == $past(io_rdiActive && (io_retrain || gives_up))
  );

  // Time without an Ack or Nak. It counts only in Active with a flit in the
  // buffer, and a Retrain doesn't change it.
  wire has_flit = io_on && io_mainband_waitsForAck;
  wire counts = has_flit && io_rdiActive && !io_mainband_events_answered;
  logic [23:0] silent_in_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) silent_in_active <= '0;
    else if (!has_flit || io_mainband_events_answered || io_rdiReset) begin
      silent_in_active <= '0;
    end else if (io_rdiActive && silent_in_active != '1) begin
      silent_in_active <= silent_in_active + 24'd1;
    end
  end

  assert_retry_control_ack_timeout_not_early: assert property (
      io_ackTimeout |-> counts && io_timeoutCycles != 0 &&
      silent_in_active >= io_timeoutCycles
  );

  assert_retry_control_ack_timeout_reported: assert property (
      counts && !io_rdiReset && io_timeoutCycles != 0 &&
      silent_in_active >= io_timeoutCycles |-> io_ackTimeout
  );

  cover_retry_control_short_reset: cover property (
      io_rdiReset && !io_allShut ##1 !io_rdiReset ##[2:$] io_mainband_clear
  );

  cover_retry_control_drained_quiet: cover property (
      io_drains && io_mainband_quiet ##1 io_drained && io_drains
  );

  cover_retry_control_drained_late: cover property (
      $rose(io_drained) && io_drains && !$past(io_mainband_quiet)
  );

  cover_retry_control_remote_done: cover property (
      io_drained && io_drains ##1 !io_drains && io_halt && io_linkUp
  );

  cover_retry_control_timeout: cover property (io_ackTimeout);

  // Neither stay in Active is long enough for a timeout of its own
  logic [2:0] in_this_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      in_this_active <= '0;
    end else begin
      in_this_active <= !io_rdiActive ? '0 :
        in_this_active + 3'(in_this_active != '1);
    end
  end

  cover_retry_control_ack_timeout_across_retrain: cover property (
      io_ackTimeout && io_timeoutCycles == 5 && in_this_active < 4
  );

  cover_retry_control_retrain_held_until_rdi_leaves_active: cover property (
    $rose(io_retrain) ##[1:$] !io_retrain);

endmodule

bind RetryControlView retry_control_fv u_fv (.*);
