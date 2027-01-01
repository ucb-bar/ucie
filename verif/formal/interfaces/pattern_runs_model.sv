// Model of runs of clean iterations of a repeating pattern on one Lane.
// "Detection is considered successful if at least 16 consecutive iterations"
// are detected, so a Lane is found once 16 in a row were clean at one of the
// positions where the pattern can be. The window may open in the middle of an
// iteration, and only whole ones count.
module pattern_runs_model #(
  parameter int S = 32,

  // Pattern with its first UI in bit 0
  parameter int UI = 8,
  parameter logic [UI-1:0] PATTERN = '0,

  // Window may open at any multiple of STEP in the pattern
  parameter int STEP = 1,
  parameter int PLACES = UI / STEP
) (
  input logic clk,
  input logic rst,
  input logic start,

  // Word of the window. The word that arrives with start is its first.
  input logic word,
  input logic [S-1:0] lane,
  output logic found,

  // For each position, the clean iterations in a row so far, the maximum, and
  // whether the open iteration is wrong or began before the window
  output logic [PLACES-1:0][4:0] len,
  output logic [PLACES-1:0][4:0] most,
  output logic [PLACES-1:0] open,

  // Where in the pattern the next word starts
  output logic [PLACES-1:0][5:0] pos,

  // No UI was wrong
  output logic [PLACES-1:0] fits
);

  localparam logic [4:0] MIN_ITERATIONS = 5'd16;

  // Words that hold whole iterations always start at the same UI of the pattern
  localparam bit POSITION_CHANGES = S % UI != 0;
  localparam int LAST_UI = UI - 1;

  // Otherwise a word could end between two positions
  if (S % STEP != 0) begin : g_step_check
    initial $error("pattern_runs_model needs words of whole steps");
  end

  logic [PLACES-1:0] found_at_position;
  assign found = found_at_position != '0;

  for (genvar p = 0; p < PLACES; p++) begin : g_place
    localparam logic [5:0] FIRST = 6'(p * STEP);
    logic [5:0] position_now, position_next;
    logic [4:0] run_length_next, longest_run_next;
    logic iteration_invalid_next, no_mismatch_next;
    assign position_now = start || !POSITION_CHANGES ? FIRST : pos[p];
    assign found_at_position[p] = most[p] >= MIN_ITERATIONS;

    always_comb begin
      run_length_next = start ? '0 : len[p];
      longest_run_next = start ? '0 : most[p];
      iteration_invalid_next = start ? FIRST != '0 : open[p];
      no_mismatch_next = start || fits[p];
      position_next = position_now;
      if (word) begin
        for (int i = 0; i < S; i++) begin
          int pattern_ui;
          pattern_ui = POSITION_CHANGES ?
              32'(position_now) + i : (p * STEP + i) % UI;
          if (POSITION_CHANGES && pattern_ui >= UI) begin
            pattern_ui = pattern_ui - UI;
          end
          if (POSITION_CHANGES && pattern_ui >= UI) begin
            pattern_ui = pattern_ui - UI;
          end
          if (lane[i] != PATTERN[pattern_ui]) begin
            {iteration_invalid_next, no_mismatch_next} = 2'b10;
          end
          if (pattern_ui == LAST_UI) begin
            // Counting one past 16 distinguishes a run of exactly 16 from a
            // longer one
            run_length_next = iteration_invalid_next ?
                '0 : run_length_next > MIN_ITERATIONS ?
                run_length_next : run_length_next + 5'd1;
            if (run_length_next > longest_run_next) begin
              longest_run_next = run_length_next;
            end
            iteration_invalid_next = 1'b0;
          end
        end
        for (int q = 0; q < PLACES; q++) begin
          if (position_now == 6'(q * STEP)) begin
            position_next = 6'((q * STEP + S) % UI);
          end
        end
      end
    end

    always_ff @(posedge clk) begin
      if (rst) begin
        {len[p], most[p], open[p], pos[p], fits[p]} <= '0;
      end else begin
        {len[p], most[p], open[p]} <= {run_length_next, longest_run_next,
            iteration_invalid_next};
        {pos[p], fits[p]} <= {position_next, no_mismatch_next};
      end
    end
  end

endmodule
