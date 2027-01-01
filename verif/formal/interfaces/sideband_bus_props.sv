// One direction of the cfg bus of RDI or FDI, with the credits returned for it.
// The rules of the side under test are asserts and those of the other side are
// assumes. It also assembles the phases for the surrounding checker.

module sideband_bus_props
  import sideband_packet_pkg::*;
#(
  parameter bit SENDER_IS_DUT = 1'b1,
  parameter int WIDTH = 32,
  parameter int CREDITS = 4,

  // Width of the credit count, with one bit to spare
  localparam int CREDIT_WIDTH = $clog2(CREDITS + 1) + 1
) (
  input logic clk,
  input logic rst,
  input logic valid,
  input logic [WIDTH-1:0] bits,
  input logic credit_return,

  // First and the last phase of a packet, with the whole packet in the last
  output logic first,
  output logic last,
  output packet_t packet,
  output opcode_t opcode,
  output logic inside_packet,

  // Credits remaining at the sender
  output logic [CREDIT_WIDTH-1:0] credits
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int HEADER_PHASES = SERIAL_BITS / WIDTH;
  localparam int PHASE_WIDTH = $clog2(2 * HEADER_PHASES);

  ///////////////////////
  // Packet on the bus //
  ///////////////////////
  logic [PHASE_WIDTH-1:0] phase;
  opcode_t opcode_q;
  packet_t packet_q;
  assign inside_packet = phase != '0;
  assign first = valid && !inside_packet;
  assign opcode = first ?
    sideband_packet_pkg::opcode(packet_t'(bits)) : opcode_q;
  assign last = valid && phase ==
    PHASE_WIDTH'((has_data(opcode) ? 2 : 1) * HEADER_PHASES - 1);
  always_comb begin
    packet = packet_q;
    packet[phase * WIDTH +: WIDTH] = bits;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      phase <= '0;
      opcode_q <= '0;
      packet_q <= '0;
    end else if (valid) begin
      phase <= last ? '0 : phase + 1'b1;
      opcode_q <= opcode;
      packet_q <= last ? '0 : packet;
    end
  end

  /////////////
  // Credits //
  /////////////
  // A completion uses none
  wire credit_used = first && !is_completion(opcode);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      credits <= CREDIT_WIDTH'(CREDITS);
    end else begin
      credits <= credits - CREDIT_WIDTH'(credit_used) +
        CREDIT_WIDTH'(credit_return);
    end
  end

  ///////////
  // Rules //
  ///////////
  // No gap between the phases of a packet, whatever happens meanwhile
  property p_packet_phases_without_gap;
    inside_packet |-> valid;
  endproperty
  property p_opcode_supported;
    first |-> is_known_opcode(opcode);
  endproperty
  property p_packet_has_credit;
    credit_used |-> credits != '0;
  endproperty
  property p_upper_data_zero;
    last && has_data_32(opcode) |->
      packet[PACKET_BITS-1 -: SHORT_DATA_BITS] == '0;
  endproperty

  // No more credits are returned than were used. A difference computed in the
  // width of the counter would wrap when no credit is left, and would hide a
  // sender that uses the credit returned in the same cycle.
  property p_credit_return_only_for_used_credit;
    credit_return |-> int'(credits) < CREDITS + int'(credit_used);
  endproperty

  // Every signal is 0 out of reset
  property p_outputs_low_in_reset;
    rst ##1 !rst |-> !valid && bits == '0;
  endproperty
  property p_credit_return_low_in_reset;
    rst ##1 !rst |-> !credit_return;
  endproperty

  if (SENDER_IS_DUT) begin : g_sender
    assert_sideband_bus_packet_phases_without_gap: assert property (
        p_packet_phases_without_gap
    );

    assert_sideband_bus_opcode_supported: assert property (p_opcode_supported);

    assert_sideband_bus_packet_has_credit: assert property (
        p_packet_has_credit
    );

    assert_sideband_bus_outputs_low_in_reset: assert property (
        disable iff (1'b0) p_outputs_low_in_reset
    );

    assert_sideband_bus_control_parity: assert property (
        last |-> packet[CP_BIT] == ^packet[CP_BIT-1:0]
    );

    assert_sideband_bus_data_parity: assert property (
        last |-> packet[DP_BIT] == ^packet[PACKET_BITS-1:SERIAL_BITS]
    );

    assert_sideband_bus_upper_data_zero: assert property (p_upper_data_zero);

    assume_sideband_bus_credit_return_only_for_used_credit: assume property (
        p_credit_return_only_for_used_credit
    );

    assume_sideband_bus_credit_return_low_in_reset: assume property (
        disable iff (1'b0)
        p_credit_return_low_in_reset
    );
  end else begin : g_receiver
    // Wrong parity is an error that the Receiver has to detect, so no parity
    // is assumed
    assume_sideband_bus_packet_phases_without_gap: assume property (
        p_packet_phases_without_gap
    );

    assume_sideband_bus_opcode_supported: assume property (p_opcode_supported);

    assume_sideband_bus_packet_has_credit: assume property (
        p_packet_has_credit
    );

    // Flipped bit there appears as a wrong parity
    assume_sideband_bus_upper_data_zero: assume property (
        last && has_data_32(opcode) && parity_good(packet) |->
          packet[PACKET_BITS-1 -: SHORT_DATA_BITS] == '0
    );

    assume_sideband_bus_outputs_low_in_reset: assume property (
        disable iff (1'b0) p_outputs_low_in_reset
    );

    assert_sideband_bus_credit_return_only_for_used_credit: assert property (
        p_credit_return_only_for_used_credit
    );

    assert_sideband_bus_credit_return_low_in_reset: assert property (
        disable iff (1'b0)
        p_credit_return_low_in_reset
    );
  end

  // One packet right behind another, and one after a pause
  cover_sideband_bus_packets_back_to_back: cover property (last ##1 first);

  cover_sideband_bus_pause_between_packets: cover property (
      last ##1 !valid ##[1:$] first
  );

  cover_sideband_bus_no_credit_available: cover property (credits == '0);

  // This would expose a sender that is one credit ahead
  cover_sideband_bus_credit_returned_with_none_available: cover property (
      credits == '0 && credit_return
  );

  cover_sideband_bus_completion_without_credit: cover property (
      first && is_completion(opcode) && credits == '0
  );

endmodule
