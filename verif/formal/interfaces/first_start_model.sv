// Reference model of where the first burst of a test with a known pattern
// starts, for any Valid. It is the first position with a frame of 17 UI, made
// of the 8 low UI before a burst, its first 8 UI and one more. One of them may
// be wrong, or the first two high UI may be lost, which a gated clock can
// cause. For words of more than 8 UI.

module first_start_model #(
  parameter int S = 32
) (
  input logic clk,
  input logic rst,

  // Test opens, or is open
  input logic opens,
  input logic on,
  input logic word,
  input logic [S-1:0] valid_ui,

  // Number of UI in the first word of a burst, 0 for a complete word, and
  // whether the burst has 8 UI in total
  input logic [$clog2(S)-1:0] first_word_ui,
  input logic is_single_group,

  // Start is in this word or in the last 8 UI of the previous one, and the
  // position counts from the first UI of the previous word
  output logic begins,
  output logic [$clog2(2*S)-1:0] at,

  // First word of the burst is complete with this word of the PHY, which
  // holds its last UI. `waits` indicates that the start is known and its word
  // isn't complete yet.
  output logic leaves,
  output logic waits,

  // Data before the start is not idle, valid together with `leaves`
  output logic crowded,

  // Valid doesn't determine this start
  output logic unsure,

  // Word of this test has arrived, followed by the history of the last words.
  // Reset counts as busy for a frame and as idle for the data before it.
  output logic had_word,
  output logic [S-1:0] vld_1,
  output logic [S-1:0] high_1,
  output logic [S-1:0] high_2,
  output logic crowded_q
);

  function automatic logic [16:0] mismatch_at(
      logic [2*S:0] v, int place, logic last);
    mismatch_at = v[place-8 +: 17] ^ 17'h10F00;

    // Burst of 8 UI has nothing after it
    if (last) mismatch_at[16] = 1'b0;
  endfunction
  function automatic logic frame_fits_at(
      logic [2*S:0] v, int place, logic last);
    logic [16:0] mismatch;
    mismatch = mismatch_at(v, place, last);
    return $onehot0(mismatch) || mismatch == 17'h00300;
  endfunction

  always_ff @(posedge clk) begin
    if (rst) begin
      vld_1 <= '1;
      {high_1, high_2} <= '0;
    end else if (word) {vld_1, high_1, high_2} <= {valid_ui, valid_ui, high_1};
  end

  // Only a word of this test can hold the start for the next word
  always_ff @(posedge clk) begin
    if (rst) had_word <= 1'b0;
    else had_word <= on && (word || had_word && !opens);
  end

  logic [2*S:0] valid_with_history;
  logic [16:0] mismatch_at_word_end;
  logic waiting, frame_found;
  logic [31:0] first_word_size;
  assign valid_with_history = {1'b0, valid_ui, vld_1};
  assign mismatch_at_word_end = mismatch_at(valid_with_history, 2 * S - 8,
      1'b1);
  assign waiting = waits && !opens;
  if (S > 8) begin : g_frame
    always_comb begin
      frame_found = 1'b0;
      unsure = 1'b0;
      at = '0;

      // First word of 8 UI is sent on with its last UI, as the clock may stop
      // there, so the UI after it at the end of the word isn't awaited. With a
      // wrong UI on either side of the start, the start may be one UI off.
      if (first_word_ui == ($clog2(S))'(8) &&
          frame_fits_at(valid_with_history, 2 * S - 8, 1'b1)) begin
        frame_found = 1'b1;
        unsure = on && word && !waiting && mismatch_at_word_end[8:7] != '0;
        at = ($clog2(2*S))'(2 * S - 8);
      end
      for (int i = 2 * S - 9; i >= S - 8; i--) begin
        if ((i >= S || had_word && !opens) &&
            frame_fits_at(valid_with_history, i, is_single_group)) begin
          frame_found = 1'b1;
          unsure = 1'b0;
          at = ($clog2(2*S))'(i);
        end
      end
    end
  end else begin : g_none
    assign {frame_found, unsure, at} = {1'b0, 1'b1, ($clog2(2*S))'(0)};
  end
  assign first_word_size = first_word_ui == '0 ? S : 32'(first_word_ui);
  assign begins = on && word && !waiting && frame_found;
  assign leaves = begins && 32'(at) + first_word_size <= 2 * S ||
      on && word && waiting;

  // Idle before a burst is at least 16 UI, of which one UI in 8 may be
  // wrong. The 8 UI next to the start are part of the frame, so these are the 8
  // UI before them.
  logic crowded_at_start;
  assign crowded_at_start = $countones(
    8'({valid_ui, high_1, high_2} >> (S + 32'(at) - 16))) > 1;
  assign crowded = begins ? crowded_at_start : crowded_q;
  always_ff @(posedge clk) begin
    if (rst) {waits, crowded_q} <= '0;
    else if (begins) {waits, crowded_q} <= {!leaves, crowded_at_start};
    else if (leaves || !on || opens) waits <= 1'b0;
  end

endmodule
