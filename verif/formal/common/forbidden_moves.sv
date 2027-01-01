// Asserts that the transitions of a state register which the spec forbids, or
// which the design never makes, don't occur. A transition is left out of the
// simulation coverage only with this proof.
module forbidden_moves #(
    parameter int STATE_WIDTH = 4,
    parameter int MOVE_COUNT = 1,
    parameter logic [MOVE_COUNT-1:0][1:0][STATE_WIDTH-1:0] MOVES = '0
) (
    input logic clk,
    input logic rst,
    input logic [STATE_WIDTH-1:0] state
);
  for (genvar i = 0; i < MOVE_COUNT; i++) begin : g_move
    assert_forbidden_move_never_made: assert property (@(posedge clk) disable iff (rst)
      state == MOVES[i][1] |=> state != MOVES[i][0]);

    cover_forbidden_move_source_state: cover property (@(posedge clk) !rst && state == MOVES[i][1]);

    cover_forbidden_move_target_state: cover property (@(posedge clk) !rst && state == MOVES[i][0]);
  end
endmodule
