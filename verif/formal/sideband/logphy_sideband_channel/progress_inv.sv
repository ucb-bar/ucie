// Helper for the eventual progress rules. It counts the chances that a waiting
// packet had, which are bounded. It makes the proofs at the ports converge and
// specifies no behavior.

module progress_inv #(
  parameter int MAX_SLOTS_TO_WAIT = 8,

  // Proves that the count advances, one bit after another. It is for counts
  // that are too long to follow step by step.
  parameter bit PROVE_BITWISE = 1'b0,
  localparam int WIDTH = $clog2(MAX_SLOTS_TO_WAIT + 1)
) (
  input logic clk,
  input logic rst,
  input logic is_waiting,
  input logic granted,
  input logic wait_canceled,

  // This occurs repeatedly, by an assumption of the surrounding checker
  input logic slot_available,

  // How many more chances it may take from here on
  input logic [WIDTH-1:0] left
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [WIDTH-1:0] slots_waited;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) slots_waited <= '0;
    else if (!is_waiting || granted) slots_waited <= '0;
    else if (slot_available && slots_waited != WIDTH'(MAX_SLOTS_TO_WAIT)) begin
      slots_waited <= slots_waited + 1'b1;
    end
  end

  assert_sideband_channel_inv_progress_wait_bounded: assert property (
      !is_waiting || (WIDTH + 1)'(slots_waited) + (WIDTH + 1)'(left) <=
        (WIDTH + 1)'(MAX_SLOTS_TO_WAIT)
  );

  assert_sideband_channel_inv_progress_waiting_stable: assert property (
      is_waiting && !granted |=> is_waiting || wait_canceled
  );

  assert_sideband_channel_inv_progress_remaining_not_zero: assert property (
      !is_waiting || granted || left != '0
  );

  // Bit i of the count eventually wraps, as the bit below it wraps twice
  if (PROVE_BITWISE) begin : g_bits
    for (genvar i = 0; i < WIDTH; i++) begin : g_bit
      assert_sideband_channel_inv_progress_remaining_decreases: assert property (
          is_waiting |->
            s_eventually (!is_waiting || granted || slot_available && &slots_waited[i:0])
      );
    end
  end

endmodule
