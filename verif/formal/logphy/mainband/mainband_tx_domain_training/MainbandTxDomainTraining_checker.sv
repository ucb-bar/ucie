// Checks the TX clock domain's lanes in training, where only the pattern
// writer may put anything on Data

module MainbandTxDomainTraining_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic ctrl_mainbandActive,
  input logic ctrl_isActive,
  input logic ctrl_continuous,
  input logic ctrl_quarterRate,
  input logic [2:0] ctrl_localTxFunctionalLanes,
  input logic tx_ready,
  input logic tx_valid,
  input logic [N_LANES*SER_RATIO-1:0] tx_data,
  input logic pattern_valid,
  input logic pattern_ready,
  input logic lp_valid,
  input logic lp_irdy,
  input logic word_clear,
  input logic word_active,
  input logic word_offer,
  input logic word_valid,
  input logic word_ready,
  input logic word_park,
  input logic [N_LANES*SER_RATIO-1:0] word_lfsr
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // ==========================================================================
  // Assume
  // ==========================================================================
  // The link is training, so it never reaches Active here
  assume_txdom_tr_training: assume property (
    !ctrl_mainbandActive && !ctrl_isActive);
  // Clock mode, rate and lane map hold, as the LTSM changes them only
  // between states
  assume_txdom_tr_modes_fixed: assume property (
    $stable(ctrl_continuous) && $stable(ctrl_quarterRate) &&
    $stable(ctrl_localTxFunctionalLanes));

  // ==========================================================================
  // Assert
  // ==========================================================================
  // Data is low on every word except a pattern word the writer hands over,
  // including the pre-drive word before a burst
  assert_txdom_tr_data_low: assert property (
    tx_valid && tx_ready && !(pattern_valid && pattern_ready) |->
      tx_data == '0);
  // clear is high outside Active, as mainband_tx_controller assumes, and no RDI
  // word reaches the controller while it is high
  assert_txdom_tr_clear: assert property (word_clear == !word_active);
  assert_txdom_tr_no_offer: assert property (word_clear |-> !word_offer);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A word goes out while a pattern word waits, as on a pre-drive
  cover_txdom_tr_pattern_waits: cover property (
    tx_valid && tx_ready && pattern_valid && !pattern_ready);
  // The RDI offers a word outside Active, which the domain holds back
  cover_txdom_tr_offer_held: cover property (lp_valid && lp_irdy);
  // A pattern word with Data on it goes out
  cover_txdom_tr_pattern_sent: cover property (
    tx_valid && tx_ready && pattern_valid && pattern_ready && tx_data != '0);
  // What the domain promises its controller, which mainband_tx_controller
  // assumes. The clock waveform's demand hold is not promised in training,
  // so its checks are bound below instead.
  TxDomainToController_props #(.DOMAIN_IS_DUT(1'b1),
    .LFSR_W(N_LANES*SER_RATIO)) u_to_ctrl (
    .clk, .rst, .valid(word_valid), .ready(word_ready), .lfsr(word_lfsr),
    .clear(word_clear), .active(word_active), .park(word_park),
    .offer(word_offer));

endmodule

bind MainbandTxDomainView MainbandTxDomainTraining_checker u_checker (.*);

// The clock waveform's checks, run on the real demand the training controls
// make, in place of the hold mainband_clock_waveform assumes
bind MainbandClockWaveform MainbandClockWaveform_props #(
  .IN_TRAINING(1'b1)
) u_wire (
  .clk(clock), .rst(reset), .tx_demand(io_txDemand),
  .analog_ready(io_analogReady), .continuous(io_continuous),
  .quarter_rate(io_quarterRate), .park_low(io_parkLow),
  .postamble_words(io_postambleWords), .clk_p(io_clkP),
  .clk_n(io_clkN), .in_idle(io_inIdle), .predrive_word(io_predriveWord),
  .tx_last_bit({
    io_txLastBit_15, io_txLastBit_14, io_txLastBit_13, io_txLastBit_12,
    io_txLastBit_11, io_txLastBit_10, io_txLastBit_9, io_txLastBit_8,
    io_txLastBit_7, io_txLastBit_6, io_txLastBit_5, io_txLastBit_4,
    io_txLastBit_3, io_txLastBit_2, io_txLastBit_1, io_txLastBit_0}),
  .park_level({
    io_parkLevel_15, io_parkLevel_14, io_parkLevel_13, io_parkLevel_12,
    io_parkLevel_11, io_parkLevel_10, io_parkLevel_9, io_parkLevel_8,
    io_parkLevel_7, io_parkLevel_6, io_parkLevel_5, io_parkLevel_4,
    io_parkLevel_3, io_parkLevel_2, io_parkLevel_1, io_parkLevel_0}));
