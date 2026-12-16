// Checks what mainband_tx_controller assumes of the TX clock domain, in
// Active only

module MainbandTxDomain_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic ctrl_mainbandActive,
  input logic ctrl_isActive,
  input logic ctrl_inLinkInit,
  input logic ctrl_inPatternState,
  input logic ctrl_txClkHeldLow,
  input logic ctrl_rxClkCalSendFwClkPattern,
  input logic ctrl_rxClkCalSendTrkPattern,
  input logic ctrl_scramblerResetLfsr,
  input logic ctrl_stallDrain,
  input logic ctrl_continuous,
  input logic ctrl_quarterRate,
  input logic [2:0] ctrl_localTxFunctionalLanes,
  input logic pattern_cross_armToggle,
  input logic pattern_cross_completeAckToggle,
  input logic lp_irdy,
  input logic lp_valid,
  input logic [N_BYTES*8-1:0] lp_data,
  input logic pl_trdy,
  input logic tx_ready,
  input logic tx_valid,
  input logic [SER_RATIO-1:0] tx_vld,
  input logic [SER_RATIO-1:0] tx_clkp,
  input logic [SER_RATIO-1:0] tx_trk,
  input logic word_track,
  input logic scr_step,
  input logic scr_reset,
  input logic word_valid,
  input logic word_ready,
  input logic word_park,
  input logic word_clear,
  input logic word_active,
  input logic word_offer,
  input logic [N_LANES*SER_RATIO-1:0] word_lfsr,
  input logic clk_demand,
  input logic clk_predrive
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Phase-1 flips every UI at half rate and every 2 UI at quarter rate
  function automatic logic clk_running(logic [SER_RATIO-1:0] c, logic quarter);
    for (int i = 1; i < SER_RATIO; i++)
      if (quarter ? (i >= 2 && c[i] == c[i-2]) : c[i] == c[i-1]) return 1'b0;
    return 1'b1;
  endfunction

  // ==========================================================================
  // Assume
  // ==========================================================================
  // Edges since reset, up to 5. Training sets the rate and lane map long before
  // Active, so Active starts five edges in, once a synchronizer landing a bit a
  // cycle late has carried them across.
  logic [2:0] age;
  always_ff @(posedge clk)
    if (rst) age <= '0;
    else if (age != 3'd5) age <= age + 3'd1;
  assume_txdom_settle: assume property (
    age != 3'd5 |-> !ctrl_mainbandActive && !ctrl_isActive);

  // The link is in Active with nothing left over from training, which the
  // LTSM owes
  assume_txdom_active: assume property (
    (ctrl_mainbandActive && ctrl_isActive || age != 3'd5) &&
    !ctrl_inLinkInit && !ctrl_inPatternState && !ctrl_txClkHeldLow &&
    !ctrl_rxClkCalSendFwClkPattern && !ctrl_rxClkCalSendTrkPattern);
  // The drain that completes the adapter's offers comes only in RDI
  // LinkError, which is outside Active
  assume_txdom_no_drain: assume property (!ctrl_stallDrain);
  // The scrambler reset never fires in Active
  assume_txdom_no_lfsr_reset: assume property (!ctrl_scramblerResetLfsr);
  // No pattern requests, so the toggles stay at their reset values
  assume_txdom_no_pattern: assume property (
    !pattern_cross_armToggle && !pattern_cross_completeAckToggle);
  // Rate and lane map hold through Active. Recal turns free running on and
  // off at any time.
  assume_txdom_modes_fixed: assume property (
    $stable(ctrl_quarterRate) && $stable(ctrl_localTxFunctionalLanes));
  // The adapter holds an offer and its data until pl_trdy, which the adapter's
  // own target will owe
  AdapterToRdiTx_props #(.ADAPTER_IS_DUT(1'b0), .W(N_BYTES*8)) u_adapter (
    .clk, .rst, .lp_irdy, .lp_valid, .lp_data, .pl_trdy, .clear(word_clear));

  // ==========================================================================
  // Assert
  // ==========================================================================
  // The scrambler holds while a word is stalled
  assert_txdom_lfsr_held: assert property (
    word_valid && !word_ready |-> !scr_step && !scr_reset);
  // It steps only when a word is sent
  assert_txdom_lfsr_steps_on_send: assert property (
    scr_step |-> word_valid && word_ready);
  // It never resets in Active
  assert_txdom_no_lfsr_reset: assert property (!scr_reset);
  // Every word the controller sends reaches the lanes
  assert_txdom_sent_reaches_lanes: assert property (
    word_valid && word_ready |-> tx_valid && tx_ready);
  // A sent word goes out under a clock toggling at rate, never on the
  // pre-drive word, whose clock is still gated and samples nothing
  assert_txdom_sent_clocked: assert property (
    word_valid && word_ready |-> clk_running(tx_clkp, ctrl_quarterRate));

  // clear is high exactly outside Active, as mainband_tx_controller assumes
  assert_txdom_clear_inactive: assert property (word_clear == !word_active);
  // A park only happens in Active, and never on a word being sent
  assert_txdom_park_idle: assert property (
    word_park |-> word_active && !(word_valid && word_ready));

  // Track runs in phase with Phase-1 of the forwarded clock
  assert_txdom_track_on_clock: assert property (
    word_track && tx_valid && tx_ready && tx_vld != '0 |-> tx_trk == tx_clkp);

  // Track on a data word at quarter rate
  cover_txdom_track_quarter: cover property (
    word_track && ctrl_quarterRate && tx_valid && tx_ready && tx_vld != '0);
  // A parked word
  cover_txdom_park: cover property (word_park && word_valid);
  // A stalled word
  cover_txdom_stall: cover property (word_valid && !word_ready);
  // A sent word
  cover_txdom_send: cover property (word_valid && word_ready);

  // What the domain promises its controller and its clock waveform, which
  // mainband_tx_controller and mainband_clock_waveform assume
  TxDomainToController_props #(.DOMAIN_IS_DUT(1'b1),
    .LFSR_W(N_LANES*SER_RATIO)) u_to_ctrl (
    .clk, .rst, .valid(word_valid), .ready(word_ready), .lfsr(word_lfsr),
    .clear(word_clear), .active(word_active), .park(word_park),
    .offer(word_offer));
  TxDomainToClock_props #(.DOMAIN_IS_DUT(1'b1)) u_to_clock (
    .clk, .rst, .tx_demand(clk_demand), .analog_ready(tx_ready),
    .predrive_word(clk_predrive));

endmodule

bind MainbandTxDomainView MainbandTxDomain_checker u_checker (.*);
