// Checks a Burst mode test on a noisy Link, where any UI of a burst may be
// wrong, for words of more than 8 UI

module burst_noise_fv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO
) (
  input logic clk,
  input logic rst,

  // Test, in its first clock and later, as in burst_errors_fv
  input logic rd_start,
  input logic taken,
  input logic burst_q,
  input logic [15:0] iterations,
  input logic [15:0] idle_length,
  input logic [15:0] test_threshold,

  // End of a noisy test, whether the start of its first burst was right,
  // and the verdict
  input logic over_noisy,
  input logic all_came,
  input logic passes,
  input logic runs_now,
  input logic [15:0] nth_now,
  input logic [16:0] gap_now,
  input logic [WORD_UI-1:0] in_burst,
  input logic [WORD_UI-1:0] wrong
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Wide enough for any test, so the count never wraps
  localparam int WRONG_COUNT_WIDTH = 34;
  logic [WRONG_COUNT_WIDTH-1:0] wrong_ui;

  // Idle between two bursts was shorter than requested, or longer
  logic idle_short, idle_long, between_bursts;
  assign between_bursts = runs_now && nth_now + 16'd1 < iterations;
  always_ff @(posedge clk) begin
    if (rst || rd_start && !taken) {wrong_ui, idle_short, idle_long} <= '0;
    else if (taken) begin
      wrong_ui <= (rd_start ?
          '0 : wrong_ui) + WRONG_COUNT_WIDTH'($countones(wrong & in_burst));
      idle_short <= !rd_start && idle_short ||
          between_bursts && gap_now < 17'(idle_length);
      idle_long <= !rd_start && idle_long ||
          between_bursts && gap_now > 17'(idle_length);
    end
  end

  // Applies to the gated and to the free-running clock
  assert_burst_errors_noise_zero: assert property (
      over_noisy && burst_q && passes && test_threshold == '0 |->
          all_came && wrong_ui == '0
  );

  // With errors allowed, noise can hide the first frame of a later burst, and
  // the reader takes a start 8 UI later. It then compares idle, in which 4 of
  // each 8 UI are wrong, while all 8 UI of the hidden frame may have been
  // wrong. So a test with more wrong UI than allowed can pass.
  //
  // With a clock that stops, no reader can detect this. The same words also
  // form a right test with an idle 8 UI longer, and the idle is only known
  // modulo 8.
  cover_burst_errors_noise_hidden_gated: cover property (
      over_noisy && burst_q && passes &&
          wrong_ui > WRONG_COUNT_WIDTH'(test_threshold) && idle_short &&
          !idle_long
  );

  // With a free-running clock each idle is as long as requested, so a reader
  // could use that length to detect the hidden frame. This design does not use
  // it, which is a limit of the design.
  cover_burst_errors_noise_hidden_free: cover property (
      over_noisy && burst_q && passes &&
          wrong_ui > WRONG_COUNT_WIDTH'(test_threshold) && !idle_short &&
          !idle_long
  );

endmodule
