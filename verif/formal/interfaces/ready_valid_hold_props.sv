// Irrevocable ready/valid channel, whose sender may not withdraw or change
// an offer. The target of the sender asserts it and the target of the consumer
// assumes it.

module ready_valid_hold_props #(
  parameter bit SENDER_IS_DUT = 1'b1,
  parameter int WIDTH = 1
) (
  input logic clk,
  input logic rst,
  input logic valid,
  input logic ready,
  input logic [WIDTH-1:0] bits
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  property p_valid_held_until_ready;
    valid && !ready |=> valid;
  endproperty

  property p_bits_stable_until_ready;
    valid && !ready |=> $stable(bits);
  endproperty

  if (SENDER_IS_DUT) begin : g_sender
    assert_ready_valid_valid_held_until_ready: assert property (
        p_valid_held_until_ready
    );

    assert_ready_valid_bits_stable_until_ready: assert property (
        p_bits_stable_until_ready
    );
  end else begin : g_consumer
    assume_ready_valid_valid_held_until_ready: assume property (
        p_valid_held_until_ready
    );

    assume_ready_valid_bits_stable_until_ready: assume property (
        p_bits_stable_until_ready
    );
  end

endmodule
