// Helper for the eventual progress rules that need only time. While a packet
// waits, time is cut into windows, and in each of them at least one of the
// packets before it leaves.

module progress_window_inv #(
  parameter int WINDOW_CYCLES = 128,
  parameter int MAX_WINDOWS_TO_WAIT = 72,
  localparam int CYCLES_NEEDED_WIDTH = $clog2(WINDOW_CYCLES) + 2,
  localparam int WINDOW_COUNT_WIDTH = $clog2(MAX_WINDOWS_TO_WAIT + 1)
) (
  input logic clk,
  input logic rst,
  input logic is_waiting,
  input logic granted,
  input logic wait_canceled,
  input logic earlier_packet_sent,

  // Maximum cycles until the next one leaves, and the packets up to this one
  input logic [CYCLES_NEEDED_WIDTH-1:0] cycles_to_next_packet,
  input logic [WINDOW_COUNT_WIDTH-1:0] left
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [$clog2(WINDOW_CYCLES)-1:0] window_cycle;
  logic earlier_packet_sent_seen, window_ends;
  assign window_ends = is_waiting && window_cycle == $bits(window_cycle)'(WINDOW_CYCLES - 1);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      window_cycle <= '0;
      earlier_packet_sent_seen <= 1'b0;
    end else if (!is_waiting || granted || window_ends) begin
      window_cycle <= '0;
      earlier_packet_sent_seen <= 1'b0;
    end else begin
      window_cycle <= window_cycle + 1'b1;
      earlier_packet_sent_seen <= earlier_packet_sent_seen || earlier_packet_sent;
    end
  end

  assert_sideband_channel_inv_progress_window_count_bounded: assert property (
      !is_waiting || earlier_packet_sent_seen ||
        CYCLES_NEEDED_WIDTH'(window_cycle) + cycles_to_next_packet <=
          CYCLES_NEEDED_WIDTH'(WINDOW_CYCLES)
  );

  assert_sideband_channel_inv_progress_window_bounded: assert property (
      !is_waiting || granted || earlier_packet_sent ||
        cycles_to_next_packet > CYCLES_NEEDED_WIDTH'(1)
  );

  assert_sideband_channel_inv_progress_window_ends_in_time: assert property (
      is_waiting |-> s_eventually (window_ends || !is_waiting || granted)
  );
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_WINDOWS_TO_WAIT), .PROVE_BITWISE(1'b1))
    u_inv_live_windows (
    .clk, .rst, .is_waiting, .granted, .wait_canceled, .slot_available(window_ends),
    .left(left + WINDOW_COUNT_WIDTH'(earlier_packet_sent_seen)));

endmodule
