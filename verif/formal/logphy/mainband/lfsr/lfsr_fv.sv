// Checks both scrambler LFSR builds bit by bit against the shift register of
// the spec. The state is unconstrained, so one step covers every state.

module lfsr_fv
  import verif_cfg_pkg::*;
  import spec_lfsr_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [N_LANES-1:0] tx_step,
  input logic [$clog2(GROUPS+1)-1:0] tx_groups,
  input logic [N_LANES-1:0] tx_reset,
  input logic [N_LANES*SER_RATIO-1:0] tx_out,
  input logic [N_LANES*23-1:0] tx_state,
  input logic [$clog2(GROUPS+1)-1:0] rx_steps,
  input logic rx_reset,
  input logic [N_LANES*SER_RATIO-1:0] rx_out,
  input logic [N_LANES*23-1:0] rx_state
);

  default disable iff (rst);

  logic first_cycle_after_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) first_cycle_after_reset <= 1'b1;
    else first_cycle_after_reset <= 1'b0;
  end

  /////////////////
  // Environment //
  /////////////////
  // The descrambler steps at most a word of groups (MainbandRxDescrambler)
  assume_lfsr_rx_steps_within_word: assume property (rx_steps <= GROUPS);

  // Pattern writer steps by at most one word, and data is always whole
  // words
  assume_lfsr_tx_groups_within_word: assume property (tx_groups <= GROUPS);

  /////////////////////////
  // Checks of each Lane //
  /////////////////////////
  for (genvar lane_index = 0; lane_index < N_LANES; lane_index++) begin : g_lane
    logic [22:0] tx_lane_state, rx_lane_state;
    assign tx_lane_state = tx_state[lane_index*23 +: 23];
    assign rx_lane_state = rx_state[lane_index*23 +: 23];

    logic [22:0] tx_state_at_ui[SER_RATIO+1];
    logic [22:0] rx_state_at_ui[SER_RATIO+1];
    logic [22:0] seed_state_at_ui[SER_RATIO+1];
    assign tx_state_at_ui[0] = tx_lane_state;
    assign rx_state_at_ui[0] = rx_lane_state;
    assign seed_state_at_ui[0] = SEED[lane_index % 8];
    for (genvar ui_index = 0; ui_index < SER_RATIO; ui_index++) begin : g_ui
      assign tx_state_at_ui[ui_index+1] = spec_ui(tx_state_at_ui[ui_index]);
      assign rx_state_at_ui[ui_index+1] = spec_ui(rx_state_at_ui[ui_index]);
      assign seed_state_at_ui[ui_index+1] = spec_ui(seed_state_at_ui[ui_index]);
    end
    logic [22:0] tx_next, rx_next;
    assign tx_next = tx_state_at_ui[GROUP_UI * tx_groups];
    assign rx_next = rx_state_at_ui[GROUP_UI * rx_steps];

    assert_lfsr_tx_seed_after_reset: assert property (
        first_cycle_after_reset || $past(tx_reset[lane_index]) |->
            tx_lane_state == SEED[lane_index % 8]
    );

    assert_lfsr_rx_seed_after_reset: assert property (
        first_cycle_after_reset |-> rx_lane_state == SEED[lane_index % 8]
    );

    // Pattern reader resets the RX register in the cycle that starts its
    // window. Without a preamble the first word of the remote may arrive in
    // that cycle. During a reset the output therefore shows the sequence from
    // the seed, and a step in that cycle starts from the seed.
    assert_lfsr_rx_steps_from_seed_on_reseed: assert property (
        !first_cycle_after_reset && $past(rx_reset) |->
            rx_lane_state == seed_state_at_ui[GROUP_UI * $past(rx_steps)]
    );

    assert_lfsr_tx_state_held_without_step: assert property (
        !tx_step[lane_index] && !tx_reset[lane_index] |=> $stable(tx_lane_state)
    );

    // Bit k of a word is the output of D22 in UI k
    for (genvar bit_index = 0; bit_index < SER_RATIO; bit_index++) begin : g_out
      assert_lfsr_tx_output_bit: assert property (
          tx_out[lane_index*SER_RATIO + bit_index] ==
              tx_state_at_ui[bit_index][22]
      );

      assert_lfsr_rx_output_bit: assert property (
          rx_out[lane_index*SER_RATIO + bit_index] == (rx_reset ?
              seed_state_at_ui[bit_index][22] : rx_state_at_ui[bit_index][22])
      );
    end

    // Step leaves the register in the state of the spec register after the
    // same number of UI
    for (genvar state_bit = 0; state_bit < 23; state_bit++) begin : g_state
      assert_lfsr_tx_state_after_step: assert property (
          tx_step[lane_index] && !tx_reset[lane_index] |=>
              tx_lane_state[state_bit] == $past(tx_next[state_bit])
      );

      assert_lfsr_rx_state_after_step: assert property (
          !rx_reset |=> rx_lane_state[state_bit] == $past(rx_next[state_bit])
      );
    end
  end

  ////////////
  // Covers //
  ////////////
  cover_lfsr_tx_consecutive_steps: cover property (
      tx_step[0] && !tx_reset[0] ##1 tx_step[0] && !tx_reset[0]
  );

  // Excludes the reset at the start
  for (genvar lane_index = 0; lane_index < N_LANES;
       lane_index++) begin : g_reseed
    cover_lfsr_tx_reseeded: cover property (
        !first_cycle_after_reset && $past(tx_reset[lane_index])
    );
  end

  cover_lfsr_rx_reseeded: cover property (
      !first_cycle_after_reset && $past(rx_reset)
  );

  cover_lfsr_rx_reseed_with_full_step: cover property (
      rx_reset && rx_steps == GROUPS
  );
  for (genvar group_count = 0; group_count <= GROUPS;
       group_count++) begin : g_steps
    cover_lfsr_tx_step_size: cover property (
        tx_step[0] && !tx_reset[0] && tx_groups == group_count
    );

    cover_lfsr_rx_step_size: cover property (
        !rx_reset && rx_steps == group_count
    );
  end

endmodule

bind LfsrView lfsr_fv u_fv (.*);
