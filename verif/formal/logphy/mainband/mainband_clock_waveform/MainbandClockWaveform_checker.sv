// Checks the forwarded clock waveform on the block alone

module MainbandClockWaveform_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic tx_demand,
  input logic analog_ready,
  input logic [N_LANES-1:0] tx_last_bit,
  input logic continuous,
  input logic quarter_rate,
  // High outside Active
  input logic park_low,
  input logic [POSTAMBLE_WORDS_W-1:0] postamble_words,
  input logic [SER_RATIO-1:0] clk_p,
  input logic [SER_RATIO-1:0] clk_n,
  input logic [N_LANES-1:0] park_level,
  input logic in_idle,
  input logic predrive_word
);

  MainbandClockWaveform_props #(.IN_TRAINING(1'b0)) u_rules (.*);

endmodule

bind MainbandClockWaveformView MainbandClockWaveform_checker u_checker (.*);
