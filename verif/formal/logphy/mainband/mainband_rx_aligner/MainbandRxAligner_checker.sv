// Checks the RX aligner against a remote that sends on the 8-UI grid at an
// unknown phase, from its last training burst into Active. A later phase
// change must show up as an error.

module MainbandRxAligner_checker
  import verif_cfg_pkg::*;
#(
  localparam int GROUPS = SER_RATIO / 8,
  localparam int LANE_W = $clog2(N_LANES)
) (
  input logic clk,
  input logic rst,
  input logic word_valid,
  input logic active,
  input logic [N_LANES*SER_RATIO-1:0] in_data,
  input logic [SER_RATIO-1:0] in_vld,
  input logic [N_LANES*SER_RATIO-1:0] out_data,
  input logic [SER_RATIO-1:0] out_vld,
  // Left unconnected, so the formal tool may pick any value
  input logic [2:0] phase,
  input logic [2:0] new_phase,
  input logic slip,
  input logic [LANE_W-1:0] lane,
  input logic [1:0] pick_grp,
  input logic pick
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // The previous raw word, for groups that straddle two words
  logic [SER_RATIO-1:0] prev_vld, prev_lane_data, lane_data;
  assign lane_data = in_data[lane*SER_RATIO +: SER_RATIO];
  always_ff @(posedge clk)
    if (rst) begin
      prev_vld <= '0;
      prev_lane_data <= '0;
    end else if (word_valid) begin
      prev_vld <= in_vld;
      prev_lane_data <= lane_data;
    end

  logic active_q;
  always_ff @(posedge clk) active_q <= !rst && active;
  // Whether the previous raw word came in Active
  logic prev_active;
  always_ff @(posedge clk)
    if (rst) prev_active <= 1'b0;
    else if (word_valid) prev_active <= active;

  // The remote moves to new_phase once, after its first data in Active
  logic seen_data, slipped, slipped_now, off_grid;
  logic [2:0] grid_phase;
  assign slipped_now = slipped || slip;
  assign grid_phase = slipped_now ? new_phase : phase;
  assign off_grid = slipped_now && new_phase != phase;
  always_ff @(posedge clk)
    if (rst) slipped <= 1'b0;
    else slipped <= slipped_now;

  // Remote groups that end in this word. Bit 0 of each window is the first
  // UI of the previous word.
  logic [2*SER_RATIO-1:0] vld_window, data_window;
  logic [6:0] first_grp_ui;
  logic [GROUPS-1:0] in_grp_raw, in_grp_idle, in_grp_data, in_grp_legal;
  logic [7:0] in_grp_byte [GROUPS];
  assign vld_window = {in_vld, prev_vld};
  assign data_window = {lane_data, prev_lane_data};
  assign first_grp_ui =
    7'(SER_RATIO - 7) + 7'((grid_phase + 3'd7) & 3'd7);
  always_comb
    for (int g = 0; g < GROUPS; g++) begin
      in_grp_raw[g] =
        word_valid && vld_window[first_grp_ui + 8*g +: 8] == 8'h0F;
      in_grp_idle[g] = vld_window[first_grp_ui + 8*g +: 8] == 8'h00;
      in_grp_legal[g] =
        vld_window[first_grp_ui + 8*g +: 8] inside {8'h0F, 8'h00};
      in_grp_byte[g] = data_window[first_grp_ui + 8*g +: 8];
    end

  // The remote's Active data starts after at least 16 idle UI, the clock
  // postamble or longer. Data groups before that in Active are the tail of
  // the last training burst, which a gated clock delivers late. They are
  // not Active data, so they must never go out as data.
  logic [1:0] idle_tail, idle_end;
  logic [1:0] idle_before [GROUPS];
  logic live;
  logic [GROUPS-1:0] live_grp, live_pre, one_idle_before, tail_grp;
  always_comb begin
    logic l;
    l = live;
    for (int g = 0; g < GROUPS; g++) begin
      if (g == 0) idle_before[g] = idle_tail;
      else if (!in_grp_idle[g-1]) idle_before[g] = 2'd0;
      else if (idle_before[g-1] == 2'd2) idle_before[g] = 2'd2;
      else idle_before[g] = idle_before[g-1] + 2'd1;
      one_idle_before[g] = idle_before[g] == 2'd1;
      live_pre[g] = l;
      if (active && in_grp_raw[g] && idle_before[g] == 2'd2) l = 1'b1;
      live_grp[g] = l;
    end
    if (!in_grp_idle[GROUPS-1]) idle_end = 2'd0;
    else if (idle_before[GROUPS-1] == 2'd2) idle_end = 2'd2;
    else idle_end = idle_before[GROUPS-1] + 2'd1;
  end
  assign in_grp_data = in_grp_raw & live_grp;
  assign tail_grp = active ? in_grp_raw & ~live_grp : '0;
  // Reset counts as busy, like the aligner, which sees no gap before its
  // first word
  always_ff @(posedge clk)
    if (rst) idle_tail <= 2'd0;
    else if (word_valid) idle_tail <= idle_end;
  always_ff @(posedge clk)
    if (rst || !active) live <= 1'b0;
    else live <= live_grp[GROUPS-1];

  always_ff @(posedge clk)
    if (rst || !active) seen_data <= 1'b0;
    else if (|in_grp_data) seen_data <= 1'b1;

  // Groups as the aligner hands them on
  logic [GROUPS-1:0] out_grp_data;
  logic out_framing_err, err_since_slip;
  always_comb begin
    out_framing_err = 1'b0;
    for (int g = 0; g < GROUPS; g++) begin
      out_grp_data[g] = word_valid && out_vld[8*g +: 8] == 8'h0F;
      if (word_valid && !(out_vld[8*g +: 8] inside {8'h0F, 8'h00}))
        out_framing_err = 1'b1;
    end
  end
  always_ff @(posedge clk)
    if (rst || !slipped_now) err_since_slip <= 1'b0;
    else if (out_framing_err) err_since_slip <= 1'b1;

  // Data groups in but not yet handed on
  logic [4:0] pending, pending_now, in_count, out_count;
  assign in_count = 5'($countones(in_grp_data));
  assign out_count = 5'($countones(out_grp_data));
  assign pending_now = pending + in_count;
  always_ff @(posedge clk)
    if (rst || !active) pending <= '0;
    else pending <= pending_now - out_count;

  // The one group the checker follows. skip counts the data groups that go out
  // ahead of it.
  logic armed, done, arm_now, tracking, hit;
  logic [4:0] skip, cur_skip;
  logic [7:0] want, cur_want, got;
  assign arm_now =
    active && !slipped_now && !armed && !done && pick && in_grp_data[pick_grp];
  assign tracking = armed || arm_now;
  assign cur_skip = armed ? skip : pending + 5'($countones(
                      in_grp_data & GROUPS'((1 << pick_grp) - 1)));
  assign cur_want = armed ? want : in_grp_byte[pick_grp];
  always_comb begin
    hit = 1'b0;
    got = 8'h00;
    for (int g = 0; g < GROUPS; g++)
      if (out_grp_data[g] &&
          $countones(out_grp_data & GROUPS'((1 << g) - 1)) == cur_skip)
      begin
        hit = 1'b1;
        got = out_data[lane*SER_RATIO + 8*g +: 8];
      end
  end
  always_ff @(posedge clk)
    if (rst) begin
      armed <= 1'b0;
      done <= 1'b0;
    end else if (tracking) begin
      armed <= !hit;
      done <= hit;
      skip <= cur_skip - out_count;
      want <= cur_want;
    end

  // ==========================================================================
  // Assume
  // ==========================================================================
  // Phases, the tracked lane and the tracked group are fixed per run
  assume_align_fixed: assume property (
    $stable(phase) && $stable(new_phase) && $stable(lane) &&
    $stable(pick_grp));
  // Active stays on once it starts
  assume_align_active_holds: assume property (active |=> active);
  // Link training sends only Continuous mode patterns with Valid framed,
  // so the tail of the last one has no idle group and no burst start
  assume_align_tail_whole: assume property (
    active |-> (in_grp_raw & ~live_pre & one_idle_before) == '0);
  // The remote's first flit waits on two sideband messages after our
  // Active, so its Active data never starts in a word from before it
  assume_align_live_starts_in_active: assume property (
    active && !live && first_grp_ui < 7'(SER_RATIO) && !prev_active |->
      !(in_grp_raw[0] && idle_before[0] == 2'd2));
  cover_align_active_no_word: cover property (
    active && !active_q && !word_valid);
  // A training tail group reaches Active, alone and next to Active data
  cover_align_tail_in_active: cover property (|tail_grp);
  cover_align_tail_then_live: cover property (|tail_grp && |in_grp_data);
  // The remote keeps to its grid, from training through Active
  assume_align_remote_grid: assume property (
    word_valid |-> &in_grp_legal);
  // A new phase only starts from idle, after the first lock
  assume_align_slip_when_idle: assume property (
    slip && !slipped |-> active && seen_data && word_valid &&
                         vld_window == 0);
  // Words keep coming
  assume_align_words_fair: assume property (s_eventually word_valid);

  // ==========================================================================
  // Assert
  // ==========================================================================
  // A legal stream never looks like a framing error downstream
  assert_align_no_false_error: assert property (
    active && !off_grid |-> !out_framing_err);
  // The tracked group comes out in order with its own byte
  assert_align_group_in_order: assert property (
    tracking && hit |-> got == cur_want);
  // No data group comes out that never went in
  assert_align_no_extra_group: assert property (
    active && !slipped_now |-> out_count <= pending_now);
  // A word holds GROUPS groups, so a group never waits longer than that
  assert_align_lag: assert property (
    active && !slipped_now |-> pending_now - out_count < 5'(GROUPS));
  // The tracked group always comes out
  assert_align_group_arrives: assert property (armed |-> s_eventually done);
  // Data off the grid the link locked to is a framing error
  assert_align_off_grid_flagged: assert property (
    off_grid && |in_grp_data |-> s_eventually err_since_slip);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A group tracked through at phase 0
  cover_align_phase_0: cover property (tracking && hit && phase == 0);
  // A group tracked through at phase 5
  cover_align_phase_5: cover property (tracking && hit && phase == 5);
  // A one group gap inside a burst
  cover_align_one_group_gap: cover property (
    active && in_grp_data[0] && !in_grp_data[1] && in_grp_data[2]);
  // A two group burst, then idle
  cover_align_short_burst: cover property (
    active && in_grp_data == 4'b0011 ##1 word_valid && in_grp_data == 0);
  // Two full data words back to back
  cover_align_back_to_back: cover property (
    active && &in_grp_data ##1 &in_grp_data);
  // The remote comes back on the same grid after idle
  cover_align_same_grid_after_idle: cover property (
    slipped && new_phase == phase && |in_grp_data);
  // The remote comes back off the grid
  cover_align_off_grid: cover property (off_grid && |in_grp_data);

endmodule

bind MainbandRxAlignerView MainbandRxAligner_checker u_checker (
  .phase(), .new_phase(), .slip(), .lane(), .pick_grp(), .pick(), .*);
