// Forbidden state transitions of the RDI controller's state registers
bind RDIStateMachine forbidden_moves #(
    .STATE_WIDTH(4), .MOVE_COUNT(15), .MOVES({
      8'h03, 8'h93, 8'ha3, 8'hb3, 8'hc3, 8'h0b, 8'h9b, 8'hab, 8'hcb,
      8'h91, 8'hc1, 8'ha1, 8'ha9, 8'hac, 8'hc9})
) u_moves (.clk(clock), .rst(reset), .state(currentState));
bind RDIController forbidden_moves #(
    .STATE_WIDTH(4), .MOVE_COUNT(3), .MOVES({8'h91, 8'hc1, 8'ha1})
) u_moves (.clk(clock), .rst(reset), .state(io_rdi_plStateSts));
bind StallRequester forbidden_moves #(
    .STATE_WIDTH(2), .MOVE_COUNT(2), .MOVES({4'b1001, 4'b1101})
) u_moves (.clk(clock), .rst(reset), .state(currentState));
bind RDIStateMachineRequester forbidden_moves #(
    .STATE_WIDTH(2), .MOVE_COUNT(1), .MOVES({4'b0010})
) u_moves (.clk(clock), .rst(reset), .state(substateReg));

module unanswered_moves (
    input logic clk,
    input logic rst,
    input logic [3:0] state
);

  // Disabled never replaces a LinkReset that has no response yet
  assert_unanswered_link_reset_not_disabled: assert property (@(posedge clk) disable iff (rst)
    state == 4'h9 |=> state != 4'hc);

  cover_unanswered_link_reset: cover property (@(posedge clk) state == 4'h9);
endmodule
bind RDIStateMachineResponder unanswered_moves u_unanswered (
    .clk(clock), .rst(reset), .state(unansweredReg));
