// Checks what the RX controller, the aligner, the descrambler and the pattern
// reader assume of the RX clock domain. The pattern reader is a black box, so
// its LFSR controls are free.

module mainband_rx_domain_fv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_WIDTH = N_LANES * SER_RATIO,
  localparam int GROUPS_PER_WORD = SER_RATIO / 8
) (
  input logic clk,
  input logic rst,
  input logic ctrl_mainbandActive,
  input logic [2:0] ctrl_localRxFunctionalLanes,
  input logic ctrl_linkInitReset,
  input logic ctrl_activeParked,
  input logic ctrl_activeEcho,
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
  input logic [WORD_WIDTH-1:0] dsc_lfsr,
  input logic rd_reset,
  input logic rd_increment,
  input logic rd_start,
  input logic rd_done,
  input logic rd_in_valid,
  input logic [SER_RATIO-1:0] rd_in_vld,
  input logic rd_in_start,
  input logic al_word_start,
  input logic rd_in_crowded,
  input logic al_start_crowded,
  input logic [SER_RATIO-1:0] rd_in_raw,
  input logic [N_LANES-1:0] ctrl_laneMaskRx,
  input logic [N_LANES-1:0] rd_lane_mask,
  input logic ctl_valid,
  input logic [SER_RATIO-1:0] ctl_vld,
  input logic ctl_clear,
  input logic ctl_clear_hist,
  input logic [2:0] ctl_lane_map,

  // Left unconnected, so the formal tool may choose any value
  input logic linkinit_left
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  function automatic logic word_has_data(logic [SER_RATIO-1:0] vld_word);
    for (int g = 0; g < GROUPS_PER_WORD; g++) begin
      if (vld_word[8*g +: 8] == 8'h0F) return 1'b1;
    end
    return 1'b0;
  endfunction

  // Valid byte of a group is 0x0F for data and 0x00 for idle. Any other
  // value is a framing error.
  function automatic logic is_framing_error(logic [SER_RATIO-1:0] vld_word);
    for (int g = 0; g < GROUPS_PER_WORD; g++) begin
      if (vld_word[8*g +: 8] != 8'h0F && vld_word[8*g +: 8] != 8'h00) begin
        return 1'b1;
      end
    end
    return 1'b0;
  endfunction

  function automatic logic is_legal_lane_code(logic [2:0] map_code);
    return map_code inside {3'b001, 3'b010, 3'b011, 3'b100, 3'b101};
  endfunction

  // LFSR value after reset, sampled on the first cycle out of reset
  logic seed_captured_q;
  logic [WORD_WIDTH-1:0] seed_q, lfsr_seed;
  always_ff @(posedge clk) begin
    if (rst) seed_captured_q <= 1'b0;
    else if (!seed_captured_q) begin
      seed_captured_q <= 1'b1;
      seed_q <= dsc_lfsr;
    end
  end
  assign lfsr_seed = seed_captured_q ? seed_q : dsc_lfsr;

  // From LINKINIT until Active, or until LINKINIT is abandoned
  logic linkinit_q, in_linkinit;
  assign in_linkinit =
    (linkinit_q || ctrl_linkInitReset) && !ctrl_mainbandActive &&
    !linkinit_left;
  always_ff @(posedge clk) begin
    if (rst) linkinit_q <= 1'b0;
    else linkinit_q <= in_linkinit;
  end

  // Descrambler has stepped on data since LINKINIT
  logic lfsr_stepped_q;
  always_ff @(posedge clk) begin
    if (rst || in_linkinit) lfsr_stepped_q <= 1'b0;
    else if (ctl_valid && word_has_data(ctl_vld)) lfsr_stepped_q <= 1'b1;
  end

  logic [2:0] edges_since_active;
  logic gate_shut;
  mainband_rx_gate_model #(.SEPARATE(SEPARATE)) u_gate (
    .clk, .rst, .active(ctrl_mainbandActive), .parked(ctrl_activeParked),
    .echo(ctrl_activeEcho), .edges_since_active, .shut(gate_shut));

  // Number of cycles for which Active was last high, up to 4, which is enough
  // to cross a synchronizer that is one cycle late
  logic [2:0] edges_active_was_up;
  always_ff @(posedge clk) begin
    if (rst) edges_active_was_up <= 3'd0;
    else if (ctrl_mainbandActive) begin
      edges_active_was_up <= edges_since_active != 3'd0 ? 3'd1 :
                             edges_active_was_up == 3'd4 ?
                                 3'd4 : edges_active_was_up + 3'd1;
    end
  end

  // Reader window, from the cycle after its start to its done, the same as
  // in the pattern_reader checker
  logic reader_window_open_q;
  always_ff @(posedge clk) begin
    if (rst) reader_window_open_q <= 1'b0;
    else if (rd_start) reader_window_open_q <= 1'b1;
    else if (rd_done) reader_window_open_q <= 1'b0;
  end

  // Number of cycles for which the lane map has held, including this one, up to
  // 5. Its synchronizer resets to 0, so reset counts as a change.
  logic [2:0] cycles_lane_map_held_q, cycles_lane_map_held;
  logic [2:0] lane_map_q;
  logic lane_map_changed;
  assign lane_map_changed = ctrl_localRxFunctionalLanes != lane_map_q;
  assign cycles_lane_map_held =
    lane_map_changed ? 3'd0 : (cycles_lane_map_held_q == 3'd5 ?
        3'd5 : cycles_lane_map_held_q + 3'd1);
  always_ff @(posedge clk) begin
    if (rst) begin
      cycles_lane_map_held_q <= 3'd0;
      lane_map_q <= 3'd0;
    end else begin
      cycles_lane_map_held_q <= cycles_lane_map_held;
      lane_map_q <= ctrl_localRxFunctionalLanes;
    end
  end

  // Number of cycles for which the lane mask of the reader has held, up to 5,
  // counted the same way
  logic [2:0] cycles_lane_mask_held;
  logic [N_LANES-1:0] lane_mask_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      cycles_lane_mask_held <= 3'd0;
      lane_mask_q <= '0;
    end else begin
      cycles_lane_mask_held <= ctrl_laneMaskRx != lane_mask_q ? 3'd0 :
                               cycles_lane_mask_held == 3'd5 ?
                                   3'd5 : cycles_lane_mask_held + 3'd1;
      lane_mask_q <= ctrl_laneMaskRx;
    end
  end

  // pl_error since the last LINKINIT
  logic pl_error_seen_q;
  always_ff @(posedge clk) begin
    if (rst || ctrl_linkInitReset) pl_error_seen_q <= 1'b0;
    else if (pl_error) pl_error_seen_q <= 1'b1;
  end

  logic gate_was_shut_q;
  always_ff @(posedge clk) begin
    gate_was_shut_q <= rst || !ctrl_mainbandActive && (gate_shut ||
        gate_was_shut_q);
  end

  /////////////////
  // Assumptions //
  /////////////////
  // Active starts only from LINKINIT, which link_training_sm proves
  assume_mainband_rx_domain_active_from_linkinit: assume property (
      ctrl_mainbandActive && !$past(ctrl_mainbandActive) |-> $past(in_linkinit)
  );

  // After Active falls, the remote die may stop its clock 16 UI after its last
  // data, so no number of edges can be assumed. The gate is shut at that point,
  // because RDI leaves Active only then (rdi_controller
  // `assert_rdi_rx_gate_closed_before_active_exit`). It stays shut until it is
  // wanted again, also when a parked clock restarts (mainband_rx_gate
  // `assert_mainband_rx_gate_shut_after_copy_follows`).
  assume_mainband_rx_domain_gate_stays_shut: assume property (
      gate_was_shut_q && !ctrl_mainbandActive |-> gate_shut
  );

  assume_mainband_rx_domain_linkinit_outside_active: assume property (
      ctrl_linkInitReset |-> !ctrl_mainbandActive && gate_shut
  );

  // Remote die holds Valid low in LINKINIT and sends its first flit only
  // after the local Active, which the Adapter and the remote die prove
  assume_mainband_rx_domain_remote_valid_low_in_linkinit: assume property (
      in_linkinit && rx_valid |-> rx_vld == '0
  );

  // No reader window starts in LINKINIT
  // (`assert_link_training_no_reader_window_after_mbtrain`)
  assume_mainband_rx_domain_no_reader_start_in_linkinit: assume property (
      in_linkinit || ctrl_linkInitReset |-> !rd_start
  );
  if (SEPARATE) begin : g_window_left
    // Remote die may stop its clock right after the last pattern, before
    // the end of the window has crossed, so the window can still be open when
    // the clock restarts in Active. No edge falls between the reset and Active,
    // because the gate opens in the cycle in which the reset ends (logical_phy
    // `assert_logical_phy_rx_gate_opens_only_at_active_entry`, mainband_rx_gate
    // `assert_mainband_rx_gate_opens_next_edge`).
    assume_mainband_rx_domain_linkinit_reset_into_active: assume property (
        $fell(ctrl_linkInitReset) |-> ctrl_mainbandActive || linkinit_left
    );

    cover_mainband_rx_domain_reader_window_still_open: cover property (
        al_active && reader_window_open_q && dsc_vld != '0
    );
  end else begin : g_window_ended
    // With one clock the window has ended well before LINKINIT. The aligner
    // still holds the last bits of LINKSPEED, so Valid alone would not keep the
    // reader from stepping on them.
    assume_mainband_rx_domain_no_reader_window_in_linkinit: assume property (
        in_linkinit || ctrl_linkInitReset |-> !reader_window_open_q
    );
  end

  // Reader does not start before the gate is shut. The LTSM requests no
  // start until RDI has left Active
  // (`assert_link_training_rx_lane_map_moves_while_gated`), which requires a
  // shut gate (`assert_rdi_rx_gate_closed_before_active_exit`). In Active the
  // crossing may deliver a start at any time, and none may reach the reader,
  // because it would step the LFSR from the seed during data.
  logic crossing_start;
  assign crossing_start = dut.patternCross.io_engine_req_valid;

  assume_mainband_rx_domain_reader_start_on_shut_gate: assume property (
      crossing_start && !al_active |-> !ctrl_mainbandActive && gate_shut
  );

  // Reader steps the LFSR only in its window, including the start edge,
  // either on the first word of a burst or on any word once the pattern has
  // begun, as pattern_reader proves
  logic pattern_started_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      pattern_started_q <= 1'b0;
    end else begin
      pattern_started_q <= (reader_window_open_q ||
          rd_start) && rd_in_valid && rd_in_start ||
                                pattern_started_q && !rd_start;
    end
  end

  assume_pattern_reader_lfsr_steps_in_window: assume property (
      rd_increment |-> (reader_window_open_q || rd_start) && rd_in_valid &&
        (rd_in_start || pattern_started_q && !rd_start)
  );

  // It resets the LFSR only on a start, as pattern_reader proves
  assume_pattern_reader_lfsr_reset_on_start: assume property (
      rd_reset |-> rd_start
  );

  // From LINKINIT on the lane map is a code of the package
  // (`assert_link_training_up_link_lane_codes_legal`). Training may also write
  // 000b when no degrade is possible.
  assume_mainband_rx_domain_lane_map_legal: assume property (
      in_linkinit || ctrl_linkInitReset || ctrl_mainbandActive |->
        is_legal_lane_code(ctrl_localRxFunctionalLanes)
  );

  // Last change of the map precedes MBTRAIN.LINKSPEED (link_training_sm
  // `assert_link_training_rx_lane_map_held_from_linkspeed`), and it has crossed
  // before LINKINIT for these reasons. In LINKSPEED the remote die sends 4K UI
  // of LFSR with a running clock, 128 edges, and its test has a verdict before
  // LINKINIT (mbtrain `assert_mbtrain_linkspeed_leaves_after_test`). A verdict
  // without any word is a fail (pattern_reader
  // `assert_pattern_reader_lane_pass_matches_model`). With errors the remote
  // die sends an error req in place of the done req that LINKINIT needs
  // (mbtrain `assert_mbtrain_linkspeed_to_linkinit_conditions`).
  assume_mainband_rx_domain_lane_map_held_in_active: assume property (
      ctrl_mainbandActive |-> cycles_lane_map_held == 3'd5
  );

  // Map changes only in training, once the gate is shut
  assume_mainband_rx_domain_lane_map_changes_in_training: assume property (
      lane_map_changed |-> gate_shut && !ctrl_mainbandActive
  );

  ////////////////
  // Assertions //
  ////////////////
  // Active reaches the aligner on the edge on which it starts. The first flit
  // of the remote die follows the local Active, so it is delivered in a word of
  // Active.
  assert_mainband_rx_domain_aligner_active_in_active: assert property (
      ctrl_mainbandActive |-> al_active
  );

  // After the remote die has parked its clock, no word reaches the controller
  // or RDI outside Active. The next words after a restart are training words.
  assert_mainband_rx_domain_quiet_on_parked_clock: assert property (
      !ctrl_mainbandActive && ctrl_activeParked |->
        !ctl_valid && !pl_valid && !pl_error
  );

  // On a running clock Active falls through its synchronizer and never
  // directly, so an edge that could sample it during the change still has it
  // high. The CDC run waives the direct path for the rise and can't detect
  // whether the synchronized fall is missing.
  //
  // Active too short to cross falls directly. The first flit of the remote
  // die follows the local Active by a sideband message, far more edges than
  // that, so Valid is still idle and the level has no effect.
  if (SEPARATE) begin : g_fall_sep
    assert_mainband_rx_domain_active_falls_synchronized: assert property (
        edges_active_was_up == 3'd4 && edges_since_active == 3'd0 &&
            !ctrl_mainbandActive &&
        !ctrl_activeParked |-> al_active
    );

    cover_mainband_rx_domain_active_falls_on_running_clock: cover property (
        edges_active_was_up == 3'd4 && edges_since_active == 3'd0 &&
            !ctrl_mainbandActive &&
        !ctrl_activeParked
    );
  end

  // Controller is cleared exactly outside Active, as it assumes
  assert_mainband_rx_domain_controller_clear_outside_active: assert property (
      ctl_clear == !al_active
  );

  assert_mainband_rx_domain_controller_lane_map_legal: assert property (
      !ctl_clear |-> is_legal_lane_code(ctl_lane_map)
  );

  assert_mainband_rx_domain_controller_lane_map_held: assert property (
      !ctl_clear |-> $stable(ctl_lane_map)
  );

  // No word reaches the controller while its framing history clears
  assert_mainband_rx_domain_no_word_while_history_clears: assert property (
      ctl_clear_hist |-> !ctl_valid
  );

  // The only data in Active is what the remote die frames with Valid after the
  // local Active starts. Training bits that remain in the aligner are delivered
  // when a parked clock restarts, and must not reach the controller as a word.
  logic remote_data_seen_q;
  always_ff @(posedge clk) begin
    if (rst || ctl_clear) remote_data_seen_q <= 1'b0;
    else if (rx_valid && rx_vld != '0) remote_data_seen_q <= 1'b1;
  end

  assert_mainband_rx_domain_no_stale_word: assert property (
      ctl_valid && ctl_vld != '0 |->
          remote_data_seen_q || rx_valid && rx_vld != '0
  );

  cover_mainband_rx_domain_first_word: cover property (
      ctl_valid && ctl_vld != '0 && !remote_data_seen_q
  );

  // Every word from the first data on reaches the controller. The build with
  // separate clocks holds words back until a burst starts, and holding a word
  // too long would lose the first data of the remote die without an error.
  assert_mainband_rx_domain_word_reaches_controller: assert property (
      al_active && rx_valid && dsc_vld != '0 && (remote_data_seen_q ||
          rx_vld != '0) |->
        ctl_valid
  );

  // Word without Valid flushes all data before it, so after a second such
  // word nothing remains in the receiver. This holds for any pause between
  // them, with the remote clock free running, gated or changing between the
  // two.
  logic last_word_idle_q;
  always_ff @(posedge clk) begin
    if (rst) last_word_idle_q <= 1'b0;
    else if (rx_valid) last_word_idle_q <= rx_vld == '0;
  end

  assert_mainband_rx_domain_idle_word_flushes: assert property (
      rx_valid && rx_vld == '0 && last_word_idle_q |->
        dsc_vld == '0 && !pl_valid && !pl_error
  );

  // In Active the aligner holds back at most a group that lacks its last UI.
  // Once Valid has been low for seven UI, the whole burst has been delivered
  // and the remote die may stop its clock. The next word, whenever it arrives,
  // contains no part of the burst.
  logic burst_ended_q;
  always_ff @(posedge clk) begin
    if (rst || !al_active) burst_ended_q <= 1'b0;
    else if (rx_valid) burst_ended_q <= rx_vld[SER_RATIO-1 -: 7] == '0;
  end

  assert_mainband_rx_domain_nothing_waits_after_idle: assert property (
      al_active && rx_valid && rx_vld == '0 && burst_ended_q |->
        dsc_vld == '0 && !pl_valid && !pl_error
  );

  cover_mainband_rx_domain_last_data_in_idle: cover property (
      pl_valid && rx_vld == '0 ##1 rx_valid && rx_vld == '0
  );

  // Aligner proof relies on this. A window may still be open.
  assert_mainband_rx_domain_no_reader_window_opens_in_active: assert property (
      al_active |-> !rd_start
  );

  // Outside Active the reader receives every start from the crossing
  assert_mainband_rx_domain_crossing_start_reaches_reader: assert property (
      !al_active |-> rd_start == crossing_start
  );

  cover_mainband_rx_domain_start_in_active: cover property (
      al_active && crossing_start && dsc_vld != '0
  );

  // Reader receives the marks of the aligner with the word to which they
  // belong
  assert_mainband_rx_domain_reader_start_marks_word: assert property (
      rd_in_start == al_word_start
  );

  assert_mainband_rx_domain_reader_crowded_marks_word: assert property (
      rd_in_crowded == al_start_crowded
  );

  assert_mainband_rx_domain_reader_raw_valid: assert property (
      rx_valid |-> rd_in_raw == rx_vld
  );

  // Reader compares the lanes that the LTSM selected. No other check would
  // find a mask bit that crossed to the wrong lane.
  assert_mainband_rx_domain_reader_lane_mask_matches: assert property (
      cycles_lane_mask_held == 3'd5 && ctrl_laneMaskRx == lane_mask_q |->
        rd_lane_mask == ctrl_laneMaskRx
  );

  // Descrambler steps on exactly the words that the controller accepts, so
  // both count the same data groups
  assert_mainband_rx_domain_lfsr_steps_with_controller: assert property (
      dsc_advance == ctl_valid && dsc_vld == ctl_vld
  );

  // Reader steps the LFSR by whole words only outside Active
  assert_mainband_rx_domain_lfsr_whole_word_outside_active: assert property (
      dsc_advance_word == (rd_increment && !al_active)
  );

  // LFSR moves only on data, a training step or a reset, never while idle,
  // which the reader assumes (`assume_pattern_reader_lfsr_held_when_idle`)
  assert_mainband_rx_domain_lfsr_held_while_idle: assert property (
      !(ctl_valid && word_has_data(ctl_vld)) && !dsc_advance_word &&
      !rd_reset && !ctrl_linkInitReset |=>
        $stable(dsc_lfsr) ||
        (ctrl_linkInitReset || rd_reset) && dsc_lfsr == lfsr_seed
  );

  // LINKINIT and the resets by the reader return the LFSR to the seed
  assert_mainband_rx_domain_lfsr_seed_on_linkinit: assert property (
      ctrl_linkInitReset |=> dsc_lfsr == lfsr_seed
  );

  assert_mainband_rx_domain_lfsr_seed_on_reader_reset: assert property (
      rd_reset && !dsc_advance_word |=> dsc_lfsr == lfsr_seed
  );

  // Without a preamble the first word of the remote die may arrive on the start
  // edge of the reader, so the descrambler has to use the seed on that edge
  assert_mainband_rx_domain_lfsr_seed_on_reset_edge: assert property (
      rd_reset |-> dsc_lfsr == lfsr_seed
  );

  // Nothing else resets the LFSR
  assert_mainband_rx_domain_lfsr_reset_only_on_cause: assert property (
      dsc_reset |-> rd_reset || ctrl_linkInitReset
  );

  // With one clock no window is open in LINKINIT, so the reader never steps the
  // LFSR away from its seed before Active. With two clocks the reset is held
  // through LINKINIT and keeps the LFSR at the seed.
  if (!SEPARATE) begin : g_no_reader
    assert_mainband_rx_domain_no_reader_step_in_linkinit: assert property (
        in_linkinit |-> !rd_increment
    );
  end

  // First data after LINKINIT is therefore descrambled from the seed, as
  // the remote die scrambles it from the seed after its own LINKINIT
  assert_mainband_rx_domain_lfsr_seed_at_first_flit: assert property (
      ctrl_mainbandActive && !lfsr_stepped_q && ctl_valid &&
          word_has_data(ctl_vld) |->
        dsc_lfsr == lfsr_seed
  );

  // pl_error is high with the corrupt word, so no later than its data, and with
  // no other word
  assert_mainband_rx_domain_error_with_bad_word: assert property (
      ctl_valid && is_framing_error(ctl_vld) |-> pl_error
  );

  assert_mainband_rx_domain_error_only_on_bad_word: assert property (
      pl_error |-> ctl_valid && is_framing_error(ctl_vld)
  );

  // pl_error and pl_valid are high only while the gate is open. In the build
  // with separate clocks the fall of the gate takes several edges to arrive, so
  // RDI waits until the gate reports shut, which the gate derives from the
  // echo, as mainband_rx_gate proves.
  assert_mainband_rx_domain_output_only_in_active: assert property (
      pl_error || pl_valid |-> al_active
  );
  if (SEPARATE) begin : g_gate_sep
    assert_mainband_rx_domain_gate_follows_active: assert property (
        al_active == (ctrl_mainbandActive ||
                      !ctrl_activeParked && ctrl_activeEcho)
    );
  end else begin : g_gate_one
    assert_mainband_rx_domain_gate_follows_active: assert property (
        al_active == ctrl_mainbandActive && ctrl_activeEcho == al_active
    );
  end

  // After a pl_error there is no pl_valid without pl_error until the LINKINIT
  // of the retrain
  assert_mainband_rx_domain_no_data_after_error: assert property (
      pl_error_seen_q |-> !pl_valid || pl_error
  );

  ////////////
  // Covers //
  ////////////
  cover_mainband_rx_domain_flit: cover property (pl_valid);

  cover_mainband_rx_domain_framing_error: cover property (pl_error);

  cover_mainband_rx_domain_flit_after_error: cover property (
      pl_error_seen_q ##1 ctrl_linkInitReset [->1] ##[1:$] pl_valid
  );

  cover_mainband_rx_domain_lfsr_step_on_data: cover property (
      ctl_valid && word_has_data(ctl_vld)
  );

  cover_mainband_rx_domain_reader_reset: cover property (rd_reset);

  // First word of the reader arrives on its start edge and steps the LFSR
  // from the seed
  cover_mainband_rx_domain_reset_and_step: cover property (
      rd_reset && dsc_advance_word
  );

  cover_mainband_rx_domain_training_step: cover property (dsc_advance_word);

  cover_mainband_rx_domain_active_after_linkinit: cover property (
      ctrl_mainbandActive && !$past(ctrl_mainbandActive)
  );

  cover_mainband_rx_domain_lane_map_change_then_active: cover property (
      $changed(ctl_lane_map) ##[1:$] ctrl_mainbandActive
  );

  // Training ended without any usable width, and a later training delivers a
  // flit
  logic no_width_seen_q;
  always_ff @(posedge clk) begin
    if (rst) no_width_seen_q <= 1'b0;
    else if (rx_valid && cycles_lane_map_held == 3'd5 &&
             ctrl_localRxFunctionalLanes == '0) no_width_seen_q <= 1'b1;
  end

  cover_mainband_rx_domain_flit_after_no_width: cover property (
      no_width_seen_q && pl_valid
  );

endmodule

bind MainbandRxDomainView mainband_rx_domain_fv u_fv (
  .linkinit_left(), .*);
