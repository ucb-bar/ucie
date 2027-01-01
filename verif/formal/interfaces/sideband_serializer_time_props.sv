// Timing of when the sideband serializer accepts an offered packet and when
// that packet has been sent. One instance is at the serializer, and the others
// at the blocks that depend on it. The reset is that of the serializer.

module sideband_serializer_time_props
  import sideband_packet_pkg::*;
#(
  parameter bit SERIALIZER_IS_DUT = 1'b0,
  localparam int LOW_UI = 32,
  localparam int SERIAL_UI = SERIAL_BITS + LOW_UI,
  localparam int PACKET_UI = 2 * SERIAL_UI,
  localparam int WAIT_WIDTH = $clog2(PACKET_UI + LOW_UI)
) (
  input logic clk,
  input logic rst,
  input logic packet_mode,
  input logic valid,
  input logic ready,
  input packet_t bits,
  input logic sending,

  // Number of cycles until the first bit of the next packet may be on the Link.
  // With 0 and 1 the line is free, as an accepted packet starts in the next
  // cycle.
  output logic [WAIT_WIDTH-1:0] wait_ui
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // One clock is one UI. The header takes 64 UI and is low for 32 more, and the
  // data takes as much again. The next packet may be accepted while the line is
  // low, and the rest of that time is added.
  typedef logic [WAIT_WIDTH-1:0] ui_t;
  wire ui_t wait_ui_next = wait_ui == '0 ? '0 : wait_ui - 1'b1;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) wait_ui <= '0;
    else if (valid && ready) begin
      wait_ui <= wait_ui_next + (packet_mode && has_data(opcode(bits)) ?
        ui_t'(PACKET_UI) : ui_t'(SERIAL_UI));
    end else begin
      wait_ui <= wait_ui_next;
    end
  end

  // It accepts the next packet as soon as the last bit has left
  property p_ready_after_last_bit;
    valid && wait_ui <= ui_t'(LOW_UI) |-> ready;
  endproperty

  // Up to the last data bit, excluding the low time after it
  property p_sending_until_last_bit;
    sending == (wait_ui > ui_t'(LOW_UI));
  endproperty

  if (SERIALIZER_IS_DUT) begin : g_serializer
    assert_serializer_time_ready_after_last_bit: assert property (
        p_ready_after_last_bit
    );

    assert_serializer_time_sending_until_last_bit: assert property (
        p_sending_until_last_bit
    );

    // A higher value would exceed what the counter can represent
    cover_serializer_time_max_wait: cover property (
        wait_ui == ui_t'(PACKET_UI + LOW_UI - 1)
    );
  end else begin : g_feeder
    assume_serializer_time_ready_after_last_bit: assume property (
        p_ready_after_last_bit
    );

    assume_serializer_time_sending_until_last_bit: assume property (
        p_sending_until_last_bit
    );
  end

endmodule
