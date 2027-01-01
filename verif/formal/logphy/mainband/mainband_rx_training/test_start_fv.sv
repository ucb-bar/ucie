// Checks a test of known length by Valid alone, for words of more than 8 UI. A
// pass requires a start that Valid marked, and the pattern from there on.

module test_start_fv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO
) (
  input logic clk,
  input logic rst,
  input logic rx_valid,
  input logic [WORD_UI-1:0] rx_vld,
  input logic rd_start,
  input logic rd_done,
  input logic rd_resp_valid,

  // Test, in its first clock and later, as in burst_errors_fv
  input logic mine_now,
  input logic mine,
  input logic test_window,
  input logic burst,
  input logic burst_q,
  input logic [15:0] burst_ui,
  input logic [15:0] iterations,
  input logic [15:0] iterations_q,
  input logic [15:0] test_threshold,
  input logic passes,

  // Noise may affect this test, and nothing of the pattern has arrived. Without
  // noise burst_errors_fv requires a fail.
  input logic nothing,

  // UI of the length that have not arrived yet, by Valid
  output logic [15:0] rest
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int KEPT_UI = RX_WORDS_IN_PHY * WORD_UI;

  logic taken, looks, begins, leaves, waits, unsure, was_told;
  logic had_word, crowded_q;
  logic [WORD_UI-1:0] valid_q, high_1, high_2;
  logic [$clog2(2*WORD_UI)-1:0] start_place;

  // State of the test:
  // - `told`, the start is marked
  // - `doubt`, Valid may mark the start wrongly
  // - `first`, the first word has not been output yet
  // - `next_at`, start of the next word, counted from the previous PHY word
  // - `wrong_ui_count`, wrong UI of the words already output
  logic told, doubt, first, whole, sure;
  logic [$clog2(2*WORD_UI)-1:0] next_at;
  logic [23:0] wrong_ui_count;
  logic [WORD_UI-1:0] word_wrong_ui;
  assign was_told = told && !rd_start;

  // Word that arrives with done is too late for the verdict
  assign taken = rx_valid && test_window && (rd_start || !rd_done);
  assign looks = mine_now && test_window && (rd_start || !rd_done) &&
                 (!was_told || waits);
  first_start_model #(.S(WORD_UI)) u_start (
    .clk, .rst, .opens(rd_start), .on(looks), .word(rx_valid),
        .valid_ui(rx_vld),
    .first_word_ui(burst_ui[$clog2(WORD_UI)-1:0]),
        .is_single_group(burst_ui == 16'd8), .begins,
        .at(start_place),
    .leaves, .waits, .crowded(), .unsure, .had_word, .vld_1(valid_q), .high_1, .high_2,
    .crowded_q);

  // Words into which the length is cut, with a short one first. At most one
  // is output with each PHY word.
  logic told_now;
  logic [$clog2(2*WORD_UI)-1:0] from;
  logic [31:0] size;
  logic [15:0] rest_ui_now;
  assign told_now = was_told || begins;
  assign from = was_told ? next_at : start_place;
  assign rest_ui_now = was_told ? rest : burst_ui;
  assign size = (first ||
      !was_told) && burst_ui % WORD_UI != 0 ? 32'(burst_ui % WORD_UI) : WORD_UI;
  assign whole = taken && told_now && rest_ui_now != '0 &&
                 32'(from) + size <= 2 * WORD_UI;
  assign word_wrong_ui = (WORD_UI'({rx_vld,
      valid_q} >> from) ^ {WORD_UI/8{8'h0F}}) &
                    ({WORD_UI{1'b1}} >> (WORD_UI - size));

  // Noise can hide the first UI of a burst, and the next burst may then start
  // before the last word of the length is output. That word is cut short, and
  // the data that arrives in its place is judged with the next burst.
  assign sure = rest_ui_now > 16'(size) || iterations == 16'd1 || rx_vld == '0;
  always_ff @(posedge clk) begin
    if (rst || !mine_now) begin
      {told, first, doubt, next_at, rest, wrong_ui_count} <= '0;
    end else begin
      told <= told_now;
      if (begins) doubt <= unsure;
      else if (rd_start) doubt <= 1'b0;
      if (rd_start || begins) begin
        first <= 1'b1;
        rest <= burst_ui;
        wrong_ui_count <= '0;
      end
      if (taken && told_now) begin
        next_at <= ($clog2(2*WORD_UI))'(
          32'(from) + (whole ? size : 0) - WORD_UI);
      end
      if (whole) begin
        first <= 1'b0;
        rest <= rest_ui_now - 16'(size);
        wrong_ui_count <= (was_told ? wrong_ui_count : '0) +
               (sure ? 24'($countones(word_wrong_ui)) : '0);
      end
    end
  end

  if (WORD_UI > 8) begin : g_long
    logic verdict;
    assign verdict = rd_resp_valid && !rd_start && mine &&
                     iterations_q != '0;

    // No pass without a start
    assert_test_start_told: assert property (verdict && passes |-> told);

    // From the start on the UI match the pattern, within the threshold. In
    // Burst mode this is the first burst.
    assert_test_start_right: assert property (
        verdict && passes && !doubt |-> wrong_ui_count <= 24'(test_threshold)
    );

    // Missing end can still be in the PHY, so no more is missing than the
    // PHY keeps. Nothing is missing from a burst.
    assert_test_start_whole: assert property (
        verdict && passes && !doubt |-> 32'(rest) <= (burst_q ? 0 : KEPT_UI)
    );

    cover_test_start_right: cover property (
        verdict && passes && wrong_ui_count == 24'(test_threshold) &&
            test_threshold > 16'd4
    );

    cover_test_start_doubt: cover property (verdict && passes && doubt);

    cover_test_start_whole: cover property (
        verdict && passes && 32'(rest) == KEPT_UI && burst_ui > rest
    );

    // If only an older pattern arrived, the length is at most that of the words
    // that the PHY had kept. In a burst two silent UI count as one wrong UI,
    // which the threshold may allow.
    assert_test_start_older: assert property (
        verdict && passes && !doubt && nothing |->
          32'(burst_ui) <= KEPT_UI + (burst_q ? 2 * 32'(test_threshold) : 0)
    );
    if (RX_WORDS_IN_PHY != 0) begin : g_kept
      cover_test_start_older: cover property (
          verdict && passes && nothing && test_threshold == '0 &&
              32'(burst_ui) == KEPT_UI &&
            !burst_q
      );

      cover_test_start_older_burst: cover property (
          verdict && passes && nothing && test_threshold == '0 &&
              32'(burst_ui) == KEPT_UI &&
            burst_q
      );
    end
  end

endmodule
