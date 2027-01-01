// Transitions that the state register of the trainer never makes
bind Trainer forbidden_moves #(
    .STATE_WIDTH(2), .MOVE_COUNT(2), .MOVES({4'b1001, 4'b1101})
) u_moves (.clk(clock), .rst(reset), .state(jobState));
