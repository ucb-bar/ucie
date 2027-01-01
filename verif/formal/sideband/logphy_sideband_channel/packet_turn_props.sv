// While a packet waits, only a bounded number of another kind go before it.
// This holds for any traffic, so nothing is assumed about how often each kind
// arrives.

module packet_turn_props #(
  parameter int MAX_OTHER_GRANTS = 1,

  // Off where the passing packets aren't known, so the rule allows more than
  // may actually pass
  parameter bit OTHER_GRANT_KNOWN = 1'b1,

  // Packet that has just arrived may miss the arbitration made in that cycle
  parameter int IDLE_CYCLES_TO_SETTLE = 2
) (
  input logic clk,
  input logic rst,
  input logic is_waiting,
  input logic granted,
  input logic other_granted
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [$clog2(IDLE_CYCLES_TO_SETTLE + 1)-1:0] waited;
  logic [$clog2(MAX_OTHER_GRANTS + 2)-1:0] other_grant_count;
  wire arbitration_settled = waited == $bits(waited)'(IDLE_CYCLES_TO_SETTLE);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      waited <= '0;
      other_grant_count <= '0;
    end else if (!is_waiting || granted) begin
      waited <= '0;
      other_grant_count <= '0;
    end else begin
      if (!arbitration_settled) waited <= waited + 1'b1;
      if (arbitration_settled && other_granted &&
        other_grant_count <= $bits(other_grant_count)'(MAX_OTHER_GRANTS)) begin
        other_grant_count <= other_grant_count + 1'b1;
      end
    end
  end

  assert_packet_turn_other_grants_bounded: assert property (
      is_waiting && arbitration_settled |->
        !other_granted || other_grant_count < $bits(other_grant_count)'(MAX_OTHER_GRANTS)
  );

  cover_packet_turn_granted: cover property (is_waiting && arbitration_settled && granted);
  if (OTHER_GRANT_KNOWN) begin : g_pass
    cover_packet_turn_granted_after_others: cover property (
        is_waiting && other_grant_count == $bits(other_grant_count)'(MAX_OTHER_GRANTS) && granted
    );
  end

endmodule
