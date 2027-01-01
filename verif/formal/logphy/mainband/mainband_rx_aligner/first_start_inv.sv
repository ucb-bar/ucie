// Helper facts about the aligner until it finds the first burst of a test that
// first_start_fv judges, for words of more than 8 UI.

module first_start_inv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO,
  localparam int LATE_UI = 8
) (
  input logic clk,
  input logic rst,

  // Test of the checker, and the words it has received
  input logic on_q,
  input logic had_word,
  input logic waits,
  input logic crowded_q,
  input logic [WORD_UI-1:0] vld_1,
  input logic [WORD_UI-1:0] high_1,
  input logic [WORD_UI-1:0] high_2,

  // State of the aligner. The first burst is found, its first word waits for
  // the rest, the kept word, the positions at its end where a burst may start,
  // and the errors so far in the frame at each position.
  input logic found,
  input logic start_waits,
  input logic crowded_held,
  input logic [7:0] last_group,
  input logic [6:0] last_ui,
  input logic [16:0] groups_before,
  input logic [LATE_UI-1:0] may_start,
  input logic [LATE_UI-1:0] none_wrong,
  input logic [LATE_UI-1:0] one_wrong,
  input logic [LATE_UI-1:0] two_lost
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic word_seen;
  always_ff @(posedge clk) begin
    if (rst) word_seen <= 1'b0;
    else word_seen <= word_seen || had_word || vld_1 != '1;
  end

  logic [LATE_UI-1:0] late_ok;
  logic [16:0] groups_ok;
  logic state_ok, ahead_ok;
  logic [2*WORD_UI-1:0] high_ui;
  assign high_ui = {high_1, high_2};
  always_comb begin
    for (int ui_index = 0; ui_index < LATE_UI; ui_index++) begin
      logic [15:0] wrong_bits;
      for (int k = 0; k < 16; k++) begin
        wrong_bits[k] = k <= 8 + ui_index &&
          vld_1[(2 * WORD_UI - 9 - ui_index + k) % WORD_UI] !=
              (k inside {[8:11]});
      end
      late_ok[ui_index] = none_wrong[ui_index] == (wrong_bits == '0) &&
        one_wrong[ui_index] == $onehot0(wrong_bits) &&
        two_lost[ui_index] == (wrong_bits == (ui_index == 0 ?
            16'h100 : 16'h300));
    end
    for (int j = 0; j < 17; j++) begin
      groups_ok[j] = groups_before[j] ==
        ($countones(8'(high_ui >> (2 * WORD_UI - 24 + j))) > 1);
    end
  end
  assign ahead_ok = last_group == vld_1[WORD_UI-1 -: 8] &&
                    last_ui == high_1[WORD_UI-1 -: 7];
  assign state_ok = !on_q ||
    found == waits && start_waits == waits &&
    (waits ? crowded_held == crowded_q : may_start == {LATE_UI{had_word}});

  // Frames that continue into the next word have no meaning before the
  // first word
  assert_first_start_late: assert property (had_word |-> late_ok == '1);

  assert_first_start_groups: assert property (&groups_ok);

  assert_first_start_ahead: assert property (ahead_ok);

  assert_first_start_state: assert property (state_ok);

endmodule
