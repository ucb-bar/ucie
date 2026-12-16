// Checks both scrambler LFSR builds bit by bit against the spec's shift
// register, from any state, so one step covers every state there is

module Lfsr_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [N_LANES-1:0] tx_step,
  input logic [N_LANES-1:0] tx_reset,
  input logic [N_LANES*SER_RATIO-1:0] tx_out,
  input logic [N_LANES*23-1:0] tx_state,
  input logic [$clog2(GROUPS+1)-1:0] rx_steps,
  input logic rx_reset,
  input logic [N_LANES*SER_RATIO-1:0] rx_out,
  input logic [N_LANES*23-1:0] rx_state
);

  default disable iff (rst);

  // ==========================================================================
  // Spec model
  // ==========================================================================
  // Seeds by logical lane number modulo 8
  localparam logic [22:0] SEED [8] = '{
    23'h1DBFBC, 23'h0607BB, 23'h1EC760, 23'h18C0DB,
    23'h010F12, 23'h19CFC9, 23'h0277CE, 23'h1BB807
  };

  // One UI of the spec's register. D22 shifts out and feeds back into D0 and
  // the XORs ahead of D2, D5, D8, D16 and D21, the terms of G(X) below X23.
  function automatic logic [22:0] spec_ui(logic [22:0] d);
    logic [22:0] n;
    n = {d[21:0], d[22]};
    n[2] ^= d[22];
    n[5] ^= d[22];
    n[8] ^= d[22];
    n[16] ^= d[22];
    n[21] ^= d[22];
    return n;
  endfunction

  // Out of reset for one cycle, when the reset value shows
  logic first;
  always_ff @(posedge clk or posedge rst)
    if (rst) first <= 1'b1;
    else first <= 1'b0;

  // ==========================================================================
  // Environment
  // ==========================================================================
  // The descrambler steps at most a word of groups (MainbandRxDescrambler)
  assume_lfsr_rx_steps: assume property (rx_steps <= GROUPS);

  // ==========================================================================
  // Per lane
  // ==========================================================================
  for (genvar l = 0; l < N_LANES; l++) begin : g_lane
    logic [22:0] tx_s, rx_s;
    assign tx_s = tx_state[l*23 +: 23];
    assign rx_s = rx_state[l*23 +: 23];

    // The spec register UI by UI from the current state
    logic [22:0] tx_ui [SER_RATIO+1];
    logic [22:0] rx_ui [SER_RATIO+1];
    assign tx_ui[0] = tx_s;
    assign rx_ui[0] = rx_s;
    for (genvar u = 0; u < SER_RATIO; u++) begin : g_ui
      assign tx_ui[u+1] = spec_ui(tx_ui[u]);
      assign rx_ui[u+1] = spec_ui(rx_ui[u]);
    end
    logic [22:0] rx_next;
    assign rx_next = rx_ui[GROUP_UI * rx_steps];

    // Out of reset and after a reset request, the lane's own seed
    assert_lfsr_tx_seed: assert property (
      first || $past(tx_reset[l]) |-> tx_s == SEED[l % 8]);
    assert_lfsr_rx_seed: assert property (
      first || $past(rx_reset) |-> rx_s == SEED[l % 8]);

    // The state holds unless stepped
    assert_lfsr_tx_hold: assert property (
      !tx_step[l] && !tx_reset[l] |=> $stable(tx_s));

    // Bit k of a word is what D22 shifts out in UI k
    for (genvar k = 0; k < SER_RATIO; k++) begin : g_out
      assert_lfsr_tx_out: assert property (
        tx_out[l*SER_RATIO + k] == tx_ui[k][22]);
      assert_lfsr_rx_out: assert property (
        rx_out[l*SER_RATIO + k] == rx_ui[k][22]);
    end

    // A step leaves the register where the spec's is after those UIs
    for (genvar b = 0; b < 23; b++) begin : g_state
      assert_lfsr_tx_step: assert property (
        tx_step[l] && !tx_reset[l] |=> tx_s[b] == $past(tx_ui[SER_RATIO][b]));
      assert_lfsr_rx_step: assert property (
        !rx_reset |=> rx_s[b] == $past(rx_next[b]));
    end
  end

  // ==========================================================================
  // Covers
  // ==========================================================================
  cover_lfsr_tx_step_twice: cover property (
    tx_step[0] && !tx_reset[0] ##1 tx_step[0] && !tx_reset[0]);
  // A reset request reseeds the state, apart from the reset at start
  for (genvar l = 0; l < N_LANES; l++) begin : g_reseed
    cover_lfsr_tx_reseed: cover property (!first && $past(tx_reset[l]));
  end
  cover_lfsr_rx_reseed: cover property (!first && $past(rx_reset));
  for (genvar n = 0; n <= GROUPS; n++) begin : g_steps
    cover_lfsr_rx_steps: cover property (!rx_reset && rx_steps == n);
  end

endmodule

bind LfsrView Lfsr_checker u_checker (.*);
