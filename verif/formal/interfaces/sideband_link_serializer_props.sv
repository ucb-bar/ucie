// Mutual guarantees of the sideband link serializer and the logic that feeds
// it. The serializer is under test in sideband_link_serializer, and the logic
// that feeds it in logphy_sideband_channel.

module sideband_link_serializer_props
  import sideband_packet_pkg::*;
#(
  parameter bit SERIALIZER_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,

  // High in PACKET mode, low in RAW mode
  input logic packet_mode,
  input logic valid,
  input logic ready,
  input packet_t bits,

  // Bits of the accepted packet are still to be sent
  input logic sending
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Opcode alone determines the length, and a reserved opcode has none. A
  // RAW word that still waits as the mode changes violates this too.
  property p_opcode_supported;
    valid && packet_mode |-> is_known_opcode(opcode(bits));
  endproperty

  // It eventually becomes ready again, with or without an offer, as the
  // sideband idle condition depends on its ready
  property p_ready_eventually;
    s_eventually ready;
  endproperty

  // It is sending from the cycle after it accepts a packet and at no other
  // time, and it is ready for the next packet only when all of this one has
  // been sent
  wire packet_accepted = valid && ready;
  property p_sending_after_accept; packet_accepted |=> sending; endproperty
  property p_sending_only_after_accept; !sending && !packet_accepted |=>
      !sending; endproperty
  property p_not_sending_when_ready; ready |-> !sending; endproperty
  // Line stays low for some time after the last bit. Until then it is ready
  // only for a packet that is offered, so ready alone shows that the line is
  // idle.
  property p_not_ready_in_low_time;
    sending ##1 !sending && !valid |-> !ready;
  endproperty

  if (SERIALIZER_IS_DUT) begin : g_serializer
    assume_link_serializer_input_opcode_supported: assume property (
        p_opcode_supported
    );

    assert_link_serializer_input_ready_eventually: assert property (
        p_ready_eventually
    );

    assert_link_serializer_input_sending_after_accept: assert property (
        p_sending_after_accept
    );

    assert_link_serializer_input_sending_only_after_accept: assert property (
        p_sending_only_after_accept
    );

    assert_link_serializer_input_not_sending_when_ready: assert property (
        p_not_sending_when_ready
    );

    assert_link_serializer_input_not_ready_in_low_time: assert property (
        p_not_ready_in_low_time
    );
  end else begin : g_feeder
    assert_link_serializer_input_opcode_supported: assert property (
        p_opcode_supported
    );

    assume_link_serializer_input_ready_eventually: assume property (
        p_ready_eventually
    );

    assume_link_serializer_input_sending_after_accept: assume property (
        p_sending_after_accept
    );

    assume_link_serializer_input_sending_only_after_accept: assume property (
        p_sending_only_after_accept
    );

    assume_link_serializer_input_not_sending_when_ready: assume property (
        p_not_sending_when_ready
    );

    assume_link_serializer_input_not_ready_in_low_time: assume property (
        p_not_ready_in_low_time
    );
  end

  cover_link_serializer_input_offer_waits_for_ready: cover property (
      valid && packet_mode && !ready ##[1:$] valid && ready
  );

endmodule
