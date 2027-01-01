// Checks where the RX aligner detects the first burst of a known pattern, with
// any values of Valid ahead of it, for words of more than 8 UI.

module first_start_fv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO
) (
  input logic clk,
  input logic rst,
  input logic word_valid,
  input logic active,
  input logic [WORD_UI-1:0] in_vld,
  input logic word_start,
  input logic start_crowded,
  input logic test_opens,
  input logic test_framed,
  input logic test_running,
  input logic [$clog2(WORD_UI)-1:0] test_first_ui,
  input logic test_one_group,

  // Left unconnected, so the formal tool may pick any value. It assigns the
  // test that opens to this checker, and the remote of aligner_bursts_fv is
  // then inactive.
  input logic pick,

  // `mine` is high if the open test belongs to this checker, and `on` is also
  // low once its first burst has been output
  output logic mine,
  output logic on
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic mine_q, on_q;
  assign mine = test_opens ? pick && WORD_UI > 8 : mine_q;
  assign on = mine && test_framed && !active && (test_opens || on_q);
  always_ff @(posedge clk) begin
    if (rst) begin
      {mine_q, on_q} <= '0;
    end else begin
      {mine_q, on_q} <= {mine, on && !unsure &&
                            !(word_valid && word_start)};
    end
  end

  // Reader counts no words before it receives a start
  assume_first_start_not_running: assume property (
      on && !test_opens |-> !test_running
  );

  logic begins, leaves, waits, crowded, unsure, had_word, crowded_q, late;
  logic [$clog2(2*WORD_UI)-1:0] start_place;
  logic [WORD_UI-1:0] previous_valid, high_1, high_2;
  first_start_model #(.S(WORD_UI)) u_start (
    .clk, .rst, .opens(test_opens), .on, .word(word_valid), .valid_ui(in_vld),
    .first_word_ui(test_first_ui), .is_single_group(test_one_group), .begins,
        .at(start_place), .leaves,
    .waits, .crowded, .unsure, .had_word, .vld_1(previous_valid), .high_1, .high_2,
    .crowded_q);
  assign late = 32'(start_place) < WORD_UI;

  if (WORD_UI > 8) begin : g_first
    // First word of the burst is marked, and none before it
    assert_first_start_start: assert property (
        on && !unsure |-> word_start == leaves
    );

    assert_first_start_crowded: assert property (
        leaves && !unsure |-> start_crowded == crowded
    );

    cover_first_start_idle: cover property (leaves && !start_crowded);

    cover_first_start_crowded: cover property (leaves && start_crowded);
    for (genvar c = 0; c < 2; c++) begin : g_value
      // Start is in the last 8 UI of the previous word
      cover_first_start_late: cover property (
          begins && late && leaves && start_crowded == 1'(c)
      );

      // The rest of the first word arrives with the next word of the PHY
      cover_first_start_waits: cover property (
          waits && leaves && start_crowded == 1'(c)
      );
    end
  end

endmodule
