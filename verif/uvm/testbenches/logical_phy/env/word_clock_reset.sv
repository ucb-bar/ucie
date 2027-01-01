// Reset of one divided clock. It is asserted immediately and released
// synchronously to that clock
module word_clock_reset (
  input  logic word_clock,
  input  logic reset,
  output logic word_reset
);
  localparam int unsigned STAGES = 3;

  logic [STAGES-1:0] waiting;

  always @(posedge word_clock or posedge reset)
    if (reset) waiting <= '1;
    else waiting <= {waiting[STAGES-2:0], 1'b0};

  initial waiting = '1;

  assign word_reset = waiting[STAGES-1];
endmodule
