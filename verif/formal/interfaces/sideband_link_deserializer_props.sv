// Guarantees of the sideband link deserializer to the logic that takes its
// packets. The deserializer is under test in sideband_link_deserializer, and
// that logic in logphy_sideband_channel.

module sideband_link_deserializer_props
  import sideband_packet_pkg::*;
#(
  parameter bit DESERIALIZER_IS_DUT = 1'b1,

  // Minimum cycles from one packet to the next. The remote needs 96 UI for
  // each, so they arrive that far apart unless one had to wait. In that case
  // two packets are in the receiver, and the next one enters as the first is
  // taken. It leaves no earlier than this many cycles after the second.
  parameter int MIN_PACKET_SPACING = 7,

  // Off where nothing is ever flushed, and then no packet may be marked for a
  // flush
  parameter bit HAS_FLUSH = 1'b1
) (
  input logic clk,
  input logic rst,

  // Link side restarts
  input logic clear,

  // Receiver is in RAW mode and no longer contains a bad header
  input logic raw_mode,
  input logic valid,
  input logic ready,

  // Upper half is meaningful only for a packet whose opcode has data. For
  // any other packet and for a RAW word it may hold anything.
  input packet_t bits,

  // Flush of register accesses has overtaken this packet
  input logic invalid,

  // High for a packet, low for a RAW word
  input logic packet_mode,

  // Bad header arrived. Its CP is wrong, or its opcode is reserved or one
  // that both sides have to agree on first, which this design never does.
  input logic control_parity_error
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int AGE_WIDTH = $clog2(MIN_PACKET_SPACING + 1);

  // New packet is offered, after none or after one that was taken
  logic offer_pending;
  wire packet_arrives = valid && !offer_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) offer_pending <= 1'b0;
    else offer_pending <= valid && !ready && !clear;
  end

  // Cycles since the last one arrived, up to the spacing
  logic [AGE_WIDTH-1:0] cycles_since_packet;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_packet <= AGE_WIDTH'(MIN_PACKET_SPACING);
    else if (packet_arrives) cycles_since_packet <= AGE_WIDTH'(1);
    else if (cycles_since_packet != AGE_WIDTH'(MIN_PACKET_SPACING)) begin
      cycles_since_packet <= cycles_since_packet + 1'b1;
    end
  end

  logic contained;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      contained <= 1'b0;
    end else begin
      contained <= (contained || control_parity_error) &&
        !raw_mode && !clear;
    end
  end

  // Report passes the packets in the receiver's queue. So a packet that was
  // sent before that header may still arrive if it was queued behind another
  // one.
  logic packet_ahead_of_error;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) packet_ahead_of_error <= 1'b0;
    else if (control_parity_error) packet_ahead_of_error <= valid;
    else if (packet_arrives || clear) packet_ahead_of_error <= 1'b0;
  end

  // Flush may still overtake a waiting register access
  property p_offer_held_until_ready;
    valid && !ready && !clear |=>
      valid && $stable({bits, packet_mode}) && (invalid || !$past(invalid));
  endproperty
  property p_min_packet_spacing;
    packet_arrives |-> cycles_since_packet == AGE_WIDTH'(MIN_PACKET_SPACING);
  endproperty

  // Opcode gives the length of the packet, so an unknown opcode makes a bad
  // header, which is never offered
  property p_opcode_supported;
    valid && packet_mode |-> is_known_opcode(opcode(bits));
  endproperty

  // Flush never invalidates a message
  property p_invalid_only_for_register_access;
    valid && invalid |-> packet_mode && !is_message(opcode(bits));
  endproperty

  // Bad header is reported and never offered. A wrong DP is the consumer's
  // concern.
  property p_control_parity;
    valid && packet_mode |-> bits[CP_BIT] == ^bits[CP_BIT-1:0];
  endproperty

  // Length of a bad packet cannot be trusted, so each word after it may be
  // data or a header. Only a word that is a message without data for the local
  // Physical Layer is offered then, as the remote answers with such messages
  // while the Link goes down.
  property p_only_phy_messages_when_contained;
    contained && packet_arrives && !packet_ahead_of_error |->
      packet_mode && opcode(bits) == OP_MESSAGE &&
        dstid(bits) == ID_REMOTE_PHY;
  endproperty

  if (DESERIALIZER_IS_DUT) begin : g_deserializer
    assert_deserializer_output_offer_held_until_ready: assert property (
        p_offer_held_until_ready
    );

    assert_deserializer_output_min_packet_spacing: assert property (
        p_min_packet_spacing
    );

    assert_deserializer_output_opcode_supported: assert property (
        p_opcode_supported
    );
    if (HAS_FLUSH) begin : g_flush
      assert_deserializer_output_invalid_only_for_register_access: assert
          property (
              p_invalid_only_for_register_access
          );
    end else begin : g_no_flush
      assert_deserializer_output_never_invalid_without_flush: assert property (
          !invalid
      );
    end

    assert_deserializer_output_control_parity: assert property (
        p_control_parity
    );

    assert_deserializer_output_only_phy_messages_when_contained: assert property
        (
            p_only_phy_messages_when_contained
        );
  end else begin : g_consumer
    assume_deserializer_output_offer_held_until_ready: assume property (
        p_offer_held_until_ready
    );

    assume_deserializer_output_min_packet_spacing: assume property (
        p_min_packet_spacing
    );

    assume_deserializer_output_opcode_supported: assume property (
        p_opcode_supported
    );

    assume_deserializer_output_invalid_only_for_register_access: assume property
        (
            p_invalid_only_for_register_access
        );

    assume_deserializer_output_control_parity: assume property (
        p_control_parity
    );

    assume_deserializer_output_only_phy_messages_when_contained: assume property
        (
            p_only_phy_messages_when_contained
        );

    // Deserializer returns to RAW mode only through its reset, after which
    // no such header precedes it
    cover_deserializer_output_packet_after_containment: cover property (
        contained ##1 !contained ##[0:$] packet_arrives
    );
  end

  cover_deserializer_output_only_phy_messages_when_contained: cover property (
      contained && packet_arrives && !packet_ahead_of_error
  );
  if (HAS_FLUSH) begin : g_invalid
    cover_deserializer_output_register_access_flushed: cover property (
        valid && invalid
    );
  end

endmodule
