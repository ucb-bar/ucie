// Settings that the TX domain gives its clock waveform. The waveform is
// proven for any park level and postamble length, so a wrong setting here would
// break the idle of the clock with nothing else to detect it. The software
// settings reset to 0, which means the spec's postamble and an alternating
// park.

module tx_clock_settings_props (
  input logic clk,
  input logic rst,
  input logic sep_build,
  input logic active,
  input logic clock_mode_training,
  input logic park_low_only,
  input logic [verif_cfg_pkg::POSTAMBLE_WORDS_W-1:0] postamble_words,

  // Settings at the waveform's inputs
  input logic clk_park_low_only,
  input logic clk_in_active,
  input logic [verif_cfg_pkg::POSTAMBLE_WORDS_W-1:0] clk_postamble_words
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // On the separate clock build each level takes its Sync3 and one cycle of
  // skew to arrive, and the single clock build takes them immediately
  localparam int SYNC_LATENCY_CYCLES = 4;
  logic [verif_cfg_pkg::POSTAMBLE_WORDS_W+2:0] clock_settings, clock_settings_q;
  logic [2:0] cycles_since_change;
  logic settled;
  assign clock_settings = {active, clock_mode_training, park_low_only,
      postamble_words};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      clock_settings_q <= '0;
      cycles_since_change <= '0;
    end else begin
      clock_settings_q <= clock_settings;
      if (clock_settings != clock_settings_q) cycles_since_change <= '0;
      else if (cycles_since_change != '1) begin
        cycles_since_change <= cycles_since_change + 3'd1;
      end
    end
  end
  assign settled = !sep_build ||
      clock_settings == clock_settings_q &&
      cycles_since_change >= 3'(SYNC_LATENCY_CYCLES);

  // Park alternates in Active unless software requested low, and training
  // always parks low, which the waveform derives from clk_in_active
  assert_tx_clock_settings_park_level_setting: assert property (
      settled |-> clk_park_low_only == park_low_only
  );

  assert_tx_clock_settings_active_setting: assert property (
      settled |-> clk_in_active == active
  );

  // Software postamble applies in Active and from MBTRAIN.VALTRAINCENTER to
  // LINKSPEED, and every other state uses the spec's postamble
  assert_tx_clock_settings_postamble_setting: assert property (
      settled |-> clk_postamble_words ==
        (active || clock_mode_training ? postamble_words : '0)
  );

endmodule
