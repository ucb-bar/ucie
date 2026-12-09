// Checks what the RX controller, the aligner, the descrambler and the
// pattern reader assume of the RX clock domain. The pattern reader is a
// black box, so its LFSR controls are free.

module MainbandRxDomain_checker
  import verif_cfg_pkg::*;
#(
  localparam int W = N_LANES * SER_RATIO,
  localparam int GROUPS = SER_RATIO / 8
) (
  input logic clk,
  input logic rst,
  input logic ctrl_mainbandActive,
  input logic [2:0] ctrl_localRxFunctionalLanes,
  input logic ctrl_linkInitReset,
  input logic pattern_cross_rxParked,
  input logic rx_valid,
  input logic rx_ready,
  input logic [SER_RATIO-1:0] rx_vld,
  input logic pl_valid,
  input logic pl_error,
  input logic al_active,
  input logic dsc_advance,
  input logic dsc_advance_word,
  input logic dsc_reset,
  input logic [SER_RATIO-1:0] dsc_vld,
  input logic [W-1:0] dsc_lfsr,
  input logic rd_reset,
  input logic rd_increment,
  input logic rd_start,
  input logic rd_done,
  input logic rd_in_valid,
  input logic [SER_RATIO-1:0] rd_in_vld,
  input logic ctl_valid,
  input logic [SER_RATIO-1:0] ctl_vld,
  input logic ctl_clear,
  input logic ctl_clear_hist,
  input logic [2:0] ctl_lane_map,
  // Left unconnected, so the formal tool may pick any value
  input logic linkinit_left
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  function automatic logic has_data(logic [SER_RATIO-1:0] v);
    for (int g = 0; g < GROUPS; g++)
      if (v[8*g +: 8] == 8'h0F) return 1'b1;
    return 1'b0;
  endfunction

  // A group's valid byte is 0x0F for data, 0x00 for idle, anything else is
  // a framing error
  function automatic logic bad_framing(logic [SER_RATIO-1:0] v);
    for (int g = 0; g < GROUPS; g++)
      if (v[8*g +: 8] != 8'h0F && v[8*g +: 8] != 8'h00) return 1'b1;
    return 1'b0;
  endfunction

  function automatic logic lane_code(logic [2:0] c);
    return c inside {3'b001, 3'b010, 3'b011, 3'b100, 3'b101};
  endfunction

  // The LFSR as reset leaves it, read on the first edge out of reset
  logic seed_ok;
  logic [W-1:0] seed_q, seed;
  always_ff @(posedge clk)
    if (rst) seed_ok <= 1'b0;
    else if (!seed_ok) begin
      seed_ok <= 1'b1;
      seed_q <= dsc_lfsr;
    end
  assign seed = seed_ok ? seed_q : dsc_lfsr;

  // From LINKINIT until Active, or until LINKINIT is given up
  logic in_linkinit, linkinit_now;
  assign linkinit_now =
    (in_linkinit || ctrl_linkInitReset) && !ctrl_mainbandActive &&
    !linkinit_left;
  always_ff @(posedge clk)
    if (rst) in_linkinit <= 1'b0;
    else in_linkinit <= linkinit_now;

  // Whether the descrambler has stepped on data since LINKINIT
  logic stepped;
  always_ff @(posedge clk)
    if (rst || linkinit_now) stepped <= 1'b0;
    else if (ctl_valid && has_data(ctl_vld)) stepped <= 1'b1;

  // Edges since Active last fell, up to 5, which is what a synchronizer landing
  // a bit a cycle late takes to cross
  logic [2:0] low_age;
  always_ff @(posedge clk)
    if (rst) low_age <= 3'd5;
    else if (ctrl_mainbandActive) low_age <= 3'd0;
    else if (low_age != 3'd5) low_age <= low_age + 3'd1;

  // The reader's window, from the cycle after its start to its done, as
  // pattern_reader models it
  logic rd_win;
  always_ff @(posedge clk)
    if (rst) rd_win <= 1'b0;
    else if (rd_start) rd_win <= 1'b1;
    else if (rd_done) rd_win <= 1'b0;

  // Edges the lane map has held for, this one included, up to 5. Its
  // synchronizer resets to 0, so reset counts as a move.
  logic [2:0] lanes_age, lanes_age_now;
  logic [2:0] lanes_q;
  logic lanes_moved;
  assign lanes_moved = ctrl_localRxFunctionalLanes != lanes_q;
  assign lanes_age_now =
    lanes_moved ? 3'd0 : (lanes_age == 3'd5 ? 3'd5 : lanes_age + 3'd1);
  always_ff @(posedge clk)
    if (rst) begin
      lanes_age <= 3'd0;
      lanes_q <= 3'd0;
    end else begin
      lanes_age <= lanes_age_now;
      lanes_q <= ctrl_localRxFunctionalLanes;
    end

  // A pl_error since the last LINKINIT
  logic err_seen;
  always_ff @(posedge clk)
    if (rst || ctrl_linkInitReset) err_seen <= 1'b0;
    else if (pl_error) err_seen <= 1'b1;

  // ==========================================================================
  // Assume
  // ==========================================================================
  // Active starts only out of LINKINIT, which link_training_sm owes
  assume_rxdom_active_from_linkinit: assume property (
    ctrl_mainbandActive && !$past(ctrl_mainbandActive) |-> $past(linkinit_now));
  // LINKINIT is never Active. It follows MBTRAIN.LINKSPEED, whose patterns
  // clock this domain well past a synchronizer since Active fell. The order
  // is link_training_sm's, the patterns are the remote's.
  assume_rxdom_linkinit_inactive: assume property (
    ctrl_linkInitReset |-> !ctrl_mainbandActive && low_age == 3'd5);
  // The remote holds Valid low in LINKINIT and sends its first flit only after
  // our Active, which the adapter and the remote owe
  assume_rxdom_remote_quiet: assume property (
    linkinit_now && rx_valid |-> rx_vld == '0);
  // No reader window is open in LINKINIT, as every one ends in training.
  // The aligner still holds the last bits of LINKSPEED, so Valid alone
  // would not keep the reader from stepping on them.
  assume_rxdom_no_window_in_linkinit: assume property (
    linkinit_now |-> !rd_win && !rd_start);
  // The reader steps the LFSR only in its window, on a word with Valid, as
  // pattern_reader proves
  assume_pr_lfsr_in_window: assume property (
    rd_increment |-> rd_win && !rd_start && rd_in_valid && rd_in_vld != '0);
  // The lane map is a code of the package, set only in training, well
  // after Active falls and before MBTRAIN.LINKSPEED, whose patterns clock
  // it across. The LTSM proves the code (`assert_lt_lane_code_up`), the
  // patterns are the remote's.
  assume_rxdom_lanes_legal: assume property (
    lane_code(ctrl_localRxFunctionalLanes));
  assume_rxdom_lanes_held: assume property (
    ctrl_mainbandActive |-> lanes_age_now == 3'd5);
  assume_rxdom_lanes_in_training: assume property (
    lanes_moved |-> low_age == 3'd5 && !ctrl_mainbandActive);

  // ==========================================================================
  // Assert
  // ==========================================================================
  // The aligner sees Active from the edge it starts, so the remote's first
  // flit, which trails our Active, lands in a word from Active
  assert_rxdom_aligner_active: assert property (
    ctrl_mainbandActive |-> al_active);
  // Once the remote has parked its clock, nothing reaches the controller or
  // RDI outside Active. The next words to restart it are training.
  assert_rxdom_quiet_parked: assert property (
    !ctrl_mainbandActive && pattern_cross_rxParked |->
      !ctl_valid && !pl_valid && !pl_error);
  // The controller is cleared exactly outside Active, as it assumes
  assert_rxdom_ctl_clear: assert property (ctl_clear == !al_active);
  // Its lane map is a code and holds while not cleared
  assert_rxdom_ctl_map_legal: assert property (
    !ctl_clear |-> lane_code(ctl_lane_map));
  assert_rxdom_ctl_map_held: assert property (
    !ctl_clear |-> $stable(ctl_lane_map));
  // No word reaches it while its framing history clears
  assert_rxdom_ctl_no_word_in_clear: assert property (
    ctl_clear_hist |-> !ctl_valid);
  // The descrambler steps on exactly the words the controller takes, so the two
  // count the same data groups
  assert_rxdom_lfsr_with_ctl: assert property (
    dsc_advance == ctl_valid && dsc_vld == ctl_vld);
  // The reader steps it by whole words only outside Active
  assert_rxdom_lfsr_word_inactive: assert property (
    dsc_advance_word == (rd_increment && !al_active));
  // It moves only on data, a training step or a reset, never while idle, which
  // the reader assumes (`assume_pr_lfsr_held`)
  assert_rxdom_lfsr_idle: assert property (
    !(ctl_valid && has_data(ctl_vld)) && !dsc_advance_word &&
    !rd_reset && !ctrl_linkInitReset |=>
      $stable(dsc_lfsr) || (ctrl_linkInitReset && dsc_lfsr == seed));
  // LINKINIT and the reader's resets return it to the seed
  assert_rxdom_lfsr_linkinit: assert property (
    ctrl_linkInitReset |=> dsc_lfsr == seed);
  assert_rxdom_lfsr_reader_reset: assert property (
    rd_reset |=> dsc_lfsr == seed);
  // With no window open in LINKINIT, the reader never steps the LFSR off
  // its seed before Active
  assert_rxdom_no_reader_in_linkinit: assert property (
    linkinit_now |-> !rd_increment);
  // So the first data after LINKINIT meets the seed, as the remote's
  // scrambler does after its own LINKINIT
  assert_rxdom_lfsr_seed_at_flit: assert property (
    ctrl_mainbandActive && !stepped && ctl_valid && has_data(ctl_vld) |->
      dsc_lfsr == seed);

  // pl_error comes with the corrupt word, so no later than its data, and with
  // nothing else
  assert_rxdom_err_with_word: assert property (
    ctl_valid && bad_framing(ctl_vld) |-> pl_error);
  assert_rxdom_err_only_bad: assert property (
    pl_error |-> ctl_valid && bad_framing(ctl_vld));
  // Only while the mainband is Active. The divided build synchronizes its
  // fall, so a corrupt word can still raise it up to four edges later.
  if (SEPARATE) begin : g_err_sep
    assert_rxdom_err_active: assert property (
      pl_error |-> ctrl_mainbandActive || low_age < 3'd4);
  end else begin : g_err_one
    assert_rxdom_err_active: assert property (
      pl_error |-> ctrl_mainbandActive);
  end
  // After it no pl_valid without pl_error until the retrain's LINKINIT
  assert_rxdom_err_squash: assert property (
    err_seen |-> !pl_valid || pl_error);

  // ==========================================================================
  // Cover
  // ==========================================================================
  cover_rxdom_flit: cover property (pl_valid);
  cover_rxdom_error: cover property (pl_error);
  cover_rxdom_flit_after_err: cover property (
    err_seen ##1 ctrl_linkInitReset [->1] ##[1:$] pl_valid);
  cover_rxdom_step: cover property (ctl_valid && has_data(ctl_vld));
  cover_rxdom_reader_reset: cover property (rd_reset);
  cover_rxdom_training_step: cover property (dsc_advance_word);
  cover_rxdom_active_after_linkinit: cover property (
    ctrl_mainbandActive && !$past(ctrl_mainbandActive));
  cover_rxdom_lane_change: cover property (
    $changed(ctl_lane_map) ##[1:$] ctrl_mainbandActive);

endmodule

bind MainbandRxDomainView MainbandRxDomain_checker u_checker (
  .linkinit_left(), .*);
