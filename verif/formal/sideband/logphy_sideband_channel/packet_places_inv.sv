// Helpers that tie a PacketPath to the positions inside where its packets wait.
// They make the proofs at the ports converge and specify no behavior.

module packet_places_inv #(
  parameter int SLOTS = 1,
  parameter int WIDTH = 1,
  parameter int PACKET_COUNT_WIDTH = 6,
  parameter bit CHECK_CONTENT = 1'b1
) (
  input logic clk,
  input logic rst,

  // Path is in sync with the storage
  input logic path_in_sync,
  input logic [SLOTS-1:0] slot_has_path_packet,
  input logic [WIDTH-1:0] bits[SLOTS],

  // Number of full positions before each one, and the total
  input logic [PACKET_COUNT_WIDTH-1:0] older_count[SLOTS],
  input logic [PACKET_COUNT_WIDTH-1:0] total_count,
  input logic [PACKET_COUNT_WIDTH-1:0] held,
  input logic followed,
  input logic [PACKET_COUNT_WIDTH-1:0] ahead,
  input logic [WIDTH-1:0] expected
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_sideband_channel_inv_position_pending_count_matches: assert property (
      !path_in_sync || held == total_count
  );

  assert_sideband_channel_inv_position_ahead_matches: assert property (
      !path_in_sync || !followed || ahead < held
  );

  // Tracked packet is in the position that has as many before it. Where a
  // path has many positions, followed_packet_inv does this instead.
  if (CHECK_CONTENT) begin : g_kept
    for (genvar slot = 0; slot < SLOTS; slot++) begin : g_place
      assert_sideband_channel_inv_position_packet_stable: assert property (
          !path_in_sync || !followed || !slot_has_path_packet[slot] || older_count[slot] != ahead ||
            bits[slot] == expected
      );
    end
  end

endmodule
