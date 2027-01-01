// Checks the RX descrambler against the scrambler of the spec. Its inputs are
// unconstrained, because the RX domain proves how they are driven
// (`assert_mainband_rx_domain_lfsr_steps_with_controller`,
// `assert_mainband_rx_domain_lfsr_whole_word_outside_active`, the reseeds by
// LINKINIT and by the pattern reader). The remote scrambles each data group
// with the next 8 bits of the sequence of the lane, and holds the sequence
// through idle groups.

module mainband_rx_descrambler_fv
  import verif_cfg_pkg::*;
  import spec_lfsr_pkg::*;
#(
  localparam int GROUPS = SER_RATIO / GROUP_UI
) (
  input logic clock,
  input logic reset,
  input logic [N_LANES*SER_RATIO-1:0] in_data,
  input logic [SER_RATIO-1:0] in_valid,
  input logic advance,
  input logic advance_word,
  input logic [$clog2(SER_RATIO/8+1)-1:0] word_groups,
  input logic reset_lfsr,
  input logic [N_LANES*SER_RATIO-1:0] out_data,
  input logic [SER_RATIO-1:0] out_valid,
  input logic [SER_RATIO-1:0] in_clk_p, in_clk_n, in_trk,
  input logic [SER_RATIO-1:0] out_clk_p, out_clk_n, out_trk,
  input logic [N_LANES*SER_RATIO-1:0] lfsr_out,

  // State of each lane register, used only to relate it to the register of the
  // spec
  input logic [N_LANES*23-1:0] lfsr_state,
  input logic [N_LANES-1:0][$clog2(GROUPS+1)-1:0] lfsr_steps
);

  default clocking cb @(posedge clock); endclocking
  default disable iff (reset);

  function automatic logic is_data_group(logic [SER_RATIO-1:0] valid_word,
      int group_index);
    return valid_word[GROUP_UI*group_index +: GROUP_UI] == 8'h0F;
  endfunction
  function automatic int unsigned data_groups_before(
      logic [SER_RATIO-1:0] valid_word,
                                              int group_index);
    int unsigned data_group_count;
    data_group_count = 0;
    for (int i = 0; i < group_index; i++) begin
      if (is_data_group(valid_word, i)) data_group_count++;
    end
    return data_group_count;
  endfunction

  // Number of groups by which the scrambler of the remote advanced. Training
  // steps by the part of a word that the remote sent, which is less than a full
  // word at the end of a burst.
  logic [$clog2(GROUPS+1)-1:0] expected_steps;
  assign expected_steps = advance_word ? word_groups :
                 advance ? data_groups_before(in_valid, GROUPS) : '0;

  // Pattern reader never requests more groups than a word holds
  assume_mainband_rx_descrambler_groups_within_word: assume property (
      advance_word |-> 32'(word_groups) <= GROUPS
  );

  // Only data is scrambled
  assert_mainband_rx_descrambler_valid_unchanged: assert property (
      out_valid == in_valid
  );

  assert_mainband_rx_descrambler_clk_track_unchanged: assert property (
      out_clk_p == in_clk_p && out_clk_n == in_clk_n && out_trk == in_trk
  );

  for (genvar lane_index = 0; lane_index < N_LANES; lane_index++) begin : g_lane
    // Reseed takes effect in the same cycle, because without a preamble the
    // first word of the remote after a held clock may arrive in that cycle
    logic [22:0] expected_state;
    logic [22:0] expected_state_at_ui[SER_RATIO+1];
    logic [SER_RATIO-1:0] expected_sequence;
    assign expected_state_at_ui[0] = reset_lfsr ?
        SEED[lane_index % 8] : expected_state;
    for (genvar ui_index = 0; ui_index < SER_RATIO; ui_index++) begin : g_ui
      assign expected_state_at_ui[ui_index+1] =
          spec_ui(expected_state_at_ui[ui_index]);
      assign expected_sequence[ui_index] = expected_state_at_ui[ui_index][22];
    end
    always_ff @(posedge clock) begin
      if (reset) expected_state <= SEED[lane_index % 8];
      else expected_state <= expected_state_at_ui[GROUP_UI * expected_steps];
    end

    // Register receives the same step count as the spec register and
    // advances in the same way from any state, so the two are always equal
    assert_mainband_rx_descrambler_step_count: assert property (
        lfsr_steps[lane_index] == expected_steps
    );
    logic [22:0] lane_state_at_ui[SER_RATIO+1];
    assign lane_state_at_ui[0] = reset_lfsr ?
        SEED[lane_index % 8] : lfsr_state[lane_index*23 +: 23];
    for (genvar ui_index = 0; ui_index < SER_RATIO; ui_index++) begin : g_own
      assign lane_state_at_ui[ui_index+1] = spec_ui(lane_state_at_ui[ui_index]);
    end
    for (genvar state_bit = 0; state_bit < 23; state_bit++) begin : g_state
      assert_mainband_rx_descrambler_next_state_bit: assert property (
          1'b1 |=>
              lfsr_state[lane_index*23 + state_bit] ==
              $past(lane_state_at_ui[GROUP_UI * expected_steps][state_bit])
      );
    end

    assert_mainband_rx_descrambler_state_matches_spec: assert property (
        lfsr_state[lane_index*23 +: 23] == expected_state
    );

    // lfsr assumes this limit (`assume_lfsr_rx_steps_within_word`)
    assert_mainband_rx_descrambler_steps_within_word: assert property (
        lfsr_steps[lane_index] <= GROUPS
    );

    // Stream holds the next UIs of the spec sequence, proven UI by UI from
    // the current state
    for (genvar ui_index = 0; ui_index < SER_RATIO; ui_index++) begin : g_stream
      assert_mainband_rx_descrambler_stream_bit: assert property (
          lfsr_out[lane_index*SER_RATIO + ui_index] ==
              lane_state_at_ui[ui_index][22]
      );
    end

    assert_mainband_rx_descrambler_stream_matches_spec: assert property (
        lfsr_out[lane_index*SER_RATIO +: SER_RATIO] == expected_sequence
    );
    for (genvar group_index = 0; group_index < GROUPS;
         group_index++) begin : g_grp
      assert_mainband_rx_descrambler_group_descrambled: assert property (
          is_data_group(in_valid, group_index) |->
            out_data[lane_index*SER_RATIO + GROUP_UI*group_index +: GROUP_UI] ==
              (in_data[lane_index*SER_RATIO + GROUP_UI*group_index +: GROUP_UI] ^
               expected_sequence[GROUP_UI*data_groups_before(in_valid,
                   group_index) +: GROUP_UI])
      );
    end
  end

  ////////////
  // Covers //
  ////////////
  // Data after an idle group in the word, and two steps in a row
  cover_mainband_rx_descrambler_idle_group_before_data: cover property (
      advance && !is_data_group(in_valid, 0) && is_data_group(in_valid, 1)
  );

  cover_mainband_rx_descrambler_consecutive_steps: cover property (
      advance && expected_steps == 3 ##1 advance && expected_steps == 2
  );

  cover_mainband_rx_descrambler_word_step_then_data: cover property (
      advance_word ##1 advance && expected_steps != 0
  );

  cover_mainband_rx_descrambler_partial_word_step: cover property (
      advance_word && word_groups == 2 ##1 advance_word && word_groups == GROUPS
  );

  // Reseed in the cycle of a word step
  cover_mainband_rx_descrambler_reseed_with_step: cover property (
      reset_lfsr && advance_word
  );

endmodule

bind MainbandRxDescrambler mainband_rx_descrambler_fv u_fv (
  .clock, .reset,
  .in_data({
    io_in_data_15, io_in_data_14, io_in_data_13, io_in_data_12, io_in_data_11,
    io_in_data_10, io_in_data_9, io_in_data_8, io_in_data_7, io_in_data_6,
    io_in_data_5, io_in_data_4, io_in_data_3, io_in_data_2, io_in_data_1,
    io_in_data_0
  }),
  .in_valid(io_in_valid), .advance(io_advance), .word_groups(io_wordGroups),
  .advance_word(io_advanceWord), .reset_lfsr(io_resetLfsr),
  .out_data({
    io_out_data_15, io_out_data_14, io_out_data_13, io_out_data_12,
    io_out_data_11, io_out_data_10, io_out_data_9, io_out_data_8,
    io_out_data_7, io_out_data_6, io_out_data_5, io_out_data_4, io_out_data_3,
    io_out_data_2, io_out_data_1, io_out_data_0
  }),
  .out_valid(io_out_valid),
  .in_clk_p(io_in_clkP), .in_clk_n(io_in_clkN), .in_trk(io_in_trk),
  .out_clk_p(io_out_clkP), .out_clk_n(io_out_clkN), .out_trk(io_out_trk),
  .lfsr_out({
    io_lfsrOutput_15, io_lfsrOutput_14, io_lfsrOutput_13, io_lfsrOutput_12,
    io_lfsrOutput_11, io_lfsrOutput_10, io_lfsrOutput_9, io_lfsrOutput_8,
    io_lfsrOutput_7, io_lfsrOutput_6, io_lfsrOutput_5, io_lfsrOutput_4,
    io_lfsrOutput_3, io_lfsrOutput_2, io_lfsrOutput_1, io_lfsrOutput_0
  }),
  .lfsr_state({
    lfsr_15.stateReg, lfsr_14.stateReg, lfsr_13.stateReg, lfsr_12.stateReg,
    lfsr_11.stateReg, lfsr_10.stateReg, lfsr_9.stateReg, lfsr_8.stateReg,
    lfsr_7.stateReg, lfsr_6.stateReg, lfsr_5.stateReg, lfsr_4.stateReg,
    lfsr_3.stateReg, lfsr_2.stateReg, lfsr_1.stateReg, lfsr.stateReg
  }),
  .lfsr_steps({
    lfsr_15.io_steps, lfsr_14.io_steps, lfsr_13.io_steps, lfsr_12.io_steps,
    lfsr_11.io_steps, lfsr_10.io_steps, lfsr_9.io_steps, lfsr_8.io_steps,
    lfsr_7.io_steps, lfsr_6.io_steps, lfsr_5.io_steps, lfsr_4.io_steps,
    lfsr_3.io_steps, lfsr_2.io_steps, lfsr_1.io_steps, lfsr.io_steps
  }));
