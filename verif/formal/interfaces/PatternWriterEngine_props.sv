// What the pattern writer promises whoever starts it. pattern_writer asserts it
// and the writer crossing assumes it. acceptable means the request can run with
// the current burst settings, which the crossing cannot see because they come
// from registers.

module PatternWriterEngine_props #(
  parameter bit ENGINE_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic ready,
  input logic complete,
  input logic acceptable
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Busy from a taken start until its complete
  logic busy;
  always_ff @(posedge clk or posedge rst)
    if (rst) busy <= 1'b0;
    else if (start && ready) busy <= 1'b1;
    else if (complete) busy <= 1'b0;

  // One pattern at a time
  property p_busy;
    ready |-> !busy;
  endproperty
  // An idle writer takes any request it can run
  property p_accept;
    start && !busy && acceptable |-> ready;
  endproperty
  // and refuses one it cannot, such as a partial burst
  property p_refuse;
    start && !acceptable |-> !ready;
  endproperty
  // It completes only a pattern it is running
  property p_complete;
    complete |-> busy;
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_pwe_busy: assert property (p_busy);
    assert_pwe_accept: assert property (p_accept);
    assert_pwe_refuse: assert property (p_refuse);
    assert_pwe_complete: assert property (p_complete);
  end else begin : g_user
    assume_pwe_busy: assume property (p_busy);
    assume_pwe_accept: assume property (p_accept);
    assume_pwe_refuse: assume property (p_refuse);
    assume_pwe_complete: assume property (p_complete);
  end

endmodule
