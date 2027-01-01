// Our own side pauses occasionally. A pause is a stretch in which the link
// could have taken a number of packets and none of the higher priority kinds
// started. It is counted in packets and not in time, so it holds for a link of
// any speed. It doesn't constrain what is sent.

module traffic_pause_props #(
  parameter int PAUSE_SLOTS = 16,

  // Waiting packet is always sent before the pause is over
  parameter bit SENT_WITHIN_PAUSE = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic enable,

  // What the check that it is sent in time depends on
  input logic traffic_bounded,
  input logic is_waiting,
  input logic new_packet_starts,
  input logic slot_available,
  output logic pause_complete
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [$clog2(PAUSE_SLOTS)-1:0] quiet_slots;
  assign pause_complete = is_waiting && !new_packet_starts && slot_available &&
    quiet_slots == $bits(quiet_slots)'(PAUSE_SLOTS - 1);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) quiet_slots <= '0;
    else if (!is_waiting || new_packet_starts || pause_complete) quiet_slots <= '0;
    else if (slot_available) quiet_slots <= quiet_slots + 1'b1;
  end

  assume_traffic_pause_comes: assume property (
      enable && is_waiting |-> s_eventually (pause_complete || !is_waiting)
  );
  if (SENT_WITHIN_PAUSE) begin : g_in_time
    assert_traffic_pause_packet_sent_in_time: assert property (
        traffic_bounded && is_waiting |-> !pause_complete
    );

    cover_traffic_pause_packet_sent: cover property (
        is_waiting && quiet_slots != '0 ##1 !is_waiting
    );
  end else begin : g_waits
    cover_traffic_pause_complete: cover property (pause_complete);
  end

endmodule
