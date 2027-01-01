// Checks one kind of packet through the block under test, which keeps each
// packet whole and in order. The parent checker marks when a packet enters and
// when one leaves.

module packet_path_props #(
  parameter int WIDTH = 1,

  // Bits in the count of packets inside. A path that holds more than it can
  // count fails the overflow check.
  parameter int PACKET_COUNT_WIDTH = 6,

  // Each packet leaves before the next one arrives
  parameter bit ONE_AT_A_TIME = 1'b0
) (
  input logic clk,
  input logic rst,

  // Everything inside is dropped, together with what arrives now
  input logic drop,

  // It is unknown which of the packets inside was dropped
  input logic unsure,
  input logic enter,
  input logic [WIDTH-1:0] enter_bits,
  input logic leave,
  input logic [WIDTH-1:0] leave_bits,

  // Left free, so a proof for the picked packet covers all packets
  input logic pick,
  output logic [PACKET_COUNT_WIDTH-1:0] held,
  output logic followed
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  always_ff @(posedge clk or posedge rst) begin
    if (rst || drop) held <= '0;
    else held <= held + PACKET_COUNT_WIDTH'(enter) - PACKET_COUNT_WIDTH'(leave);
  end

  // The other checks need these two, which keep the count from wrapping
  assert_packet_path_packet_count_no_overflow: assert property (
      enter && !drop && !unsure |-> held != '1
  );

  // Packet may go straight through in the cycle in which it arrives
  assert_packet_path_no_unrequested_packet: assert property (
      leave && !unsure |-> !drop && (held != '0 || enter)
  );

  ////////////////////
  // Tracked packet //
  ////////////////////
  logic [PACKET_COUNT_WIDTH-1:0] ahead_q;
  logic [WIDTH-1:0] expected_q;
  wire follow = !unsure && (followed || pick && enter && !drop);
  wire [PACKET_COUNT_WIDTH-1:0] ahead = followed ? ahead_q : held;
  wire [WIDTH-1:0] expected = followed ? expected_q : enter_bits;
  wire tracked_packet_is_next = follow && ahead == '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst || drop) begin
      followed <= 1'b0;
      ahead_q <= '0;
      expected_q <= '0;
    end else begin
      followed <= follow && !(tracked_packet_is_next && leave);
      ahead_q <= ahead - PACKET_COUNT_WIDTH'(leave);
      expected_q <= expected;
    end
  end

  // Lost, repeated or reordered packet leaves another packet in its place
  assert_packet_path_packets_in_order: assert property (
      tracked_packet_is_next && leave |-> leave_bits == expected
  );

  cover_packet_path_tracked_packet_leaves: cover property (
      followed && tracked_packet_is_next && leave
  );
  if (ONE_AT_A_TIME) begin : g_alone
    assert_packet_path_one_packet_at_a_time: assert property (
        enter && !drop && !unsure |-> held == '0 || leave
    );
  end else begin : g_line
    cover_packet_path_tracked_packet_behind_another: cover property (
        pick && enter && !followed && held != '0 && !leave ##[1:$]
          tracked_packet_is_next && leave
    );
  end

endmodule
