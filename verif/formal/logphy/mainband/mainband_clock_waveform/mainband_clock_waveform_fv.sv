// Checks the forwarded clock waveform on the block alone

module mainband_clock_waveform_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic tx_demand,
  input logic [SER_RATIO/8-1:0] burst_groups,
  input logic analog_ready,
  input logic [N_LANES-1:0] tx_last_bit,
  input logic continuous,
  input logic quarter_rate,
  input logic in_active,
  input logic park_low_only,
  input logic [POSTAMBLE_WORDS_W-1:0] postamble_words,
  input logic drop_burst,
  input logic [SER_RATIO-1:0] clk_p,
  input logic [SER_RATIO-1:0] clk_n,
  input logic [N_LANES-1:0] park_level,
  input logic in_idle,
  input logic owes_postamble,
  input logic predrive_word
);

  // Rate is constant here, so no change of rate cuts a burst
  mainband_clock_waveform_props #(.IS_IN_TX_DOMAIN(1'b0)) u_rules (
    .drivers_off(1'b0),
    .clk, .rst, .tx_demand, .burst_groups, .analog_ready, .tx_last_bit,
    .continuous, .quarter_rate, .in_active, .park_low_only, .postamble_words,
    .drop_burst, .clk_p, .clk_n, .park_level, .in_idle, .owes_postamble,
    .predrive_word);

endmodule

bind MainbandClockWaveformView mainband_clock_waveform_fv u_fv (.*);
