// Checks the serial packets the sideband puts on the link, at any pace of the
// packets offered and with the mode changing at any time.

module sideband_link_serializer_fv
  import verif_cfg_pkg::*, sideband_packet_pkg::*;
#(
  // Bits in the count of serial packets inside. A serializer with room for more
  // than it can count fails the overflow check.
  parameter int OWED_WIDTH = 3
) (
  input logic clk,
  input logic rst,
  input logic ctrl_txMode,
  input logic ctrl_sending,
  input logic in_ready,
  input logic in_valid,
  input logic [MSG_W-1:0] in_bits,
  input logic out_clk,
  input logic out_d0,
  input logic out_d1,
  input logic out_fwClockD0,
  input logic out_fwClockD1,
  input logic pick
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // The least number of UI low between two serial packets
  localparam int MIN_LOW = 32;
  localparam int LOW_WIDTH = $clog2(MIN_LOW + 1);
  localparam int POSITION_WIDTH = $clog2(SERIAL_BITS);

  wire in_accepted = in_valid && in_ready;
  wire packet_mode = ctrl_txMode;

  sideband_link_serializer_props #(.SERIALIZER_IS_DUT(1'b1)) u_input (
    .clk, .rst, .packet_mode, .valid(in_valid), .ready(in_ready),
    .bits(in_bits), .sending(ctrl_sending));

  ////////////////
  // Pin timing //
  ////////////////
  // A UI is a clk period. D0 is on the pin in its first half, D1 in its second.
  wire pulse = out_fwClockD0;

  // Clock falls in mid UI, where the remote samples
  assert_serializer_clock_falls: assert property (!out_fwClockD1);

  assert_serializer_data_whole_ui: assert property (out_d0 == out_d1);

  assert_serializer_data_low: assert property (!pulse |-> !out_d0);

  // Bit time never changes and never stops. Each edge samples the half
  // of the period that ends there.
  assert_serializer_bit_time_high: assert property (
      @(negedge clk) disable iff (1'b0) out_clk
  );

  assert_serializer_bit_time_low: assert property (
      @(posedge clk) disable iff (1'b0) !out_clk
  );

  ///////////////////////////
  // Serial packet framing //
  ///////////////////////////
  // Pulses of this serial packet so far, back at 0 after the last one
  logic [POSITION_WIDTH-1:0] position;
  wire last_bit = pulse && position == '1;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) position <= '0;
    else position <= position + POSITION_WIDTH'(pulse);
  end

  // UI low since the last serial packet, up to the least number
  logic [LOW_WIDTH-1:0] low_seen;
  wire low_enough = low_seen == LOW_WIDTH'(MIN_LOW);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) low_seen <= LOW_WIDTH'(MIN_LOW);
    else if (pulse) low_seen <= '0;
    else if (!low_enough) low_seen <= low_seen + 1'b1;
  end

  assert_serializer_no_gap_inside: assert property (position != '0 |-> pulse);

  // Pulse too many fails here as well
  assert_serializer_low_between: assert property (
      position == '0 && !low_enough |-> !pulse
  );

  cover_serializer_least_low: cover property (
      position == '0 && !low_enough ##1 pulse
  );

  /////////////////////////
  // Owed serial packets //
  /////////////////////////
  // A RAW word is one serial packet of 64 bits, whatever its bits are
  wire in_has_data = packet_mode && has_data(opcode(in_bits));
  logic [OWED_WIDTH-1:0] owed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      owed <= '0;
    end else begin
      owed <= owed + OWED_WIDTH'(in_accepted) +
        OWED_WIDTH'(in_accepted && in_has_data) - OWED_WIDTH'(last_bit);
    end
  end

  // The other checks need this one and the next, which keep the count from
  // wrapping
  assert_serializer_no_overflow: assert property (
      in_accepted |-> owed < OWED_WIDTH'('1) - OWED_WIDTH'(1)
  );

  // This also keeps both pins low while there is nothing to send
  assert_serializer_none_made_up: assert property (
      pulse |-> owed != '0 || in_accepted
  );

  assert_serializer_sent: assert property (
      owed != '0 |-> s_eventually last_bit
  );

  // It waits only for the low UI, as the receiver of the answer has a timeout
  assert_serializer_starts_at_once: assert property (
      owed != '0 && low_enough |-> pulse
  );

  // Sideband goes idle based on ready alone, so nothing may be in flight
  // then
  assert_serializer_ready_when_sent: assert property (in_ready |-> owed == '0);

  // Answer with a time limit depends on this. It is accepted as soon as the
  // packet ahead of it has been sent, not merely eventually.
  assert_serializer_taken_when_sent: assert property (
      in_valid && owed == '0 |-> in_ready
  );

  // RDI goes to Active once the local answer is sent, which ctrl_sending
  // reports. It is high exactly while bits remain to be sent, which includes
  // the low time between a header and its data and excludes the one after the
  // last bit.
  assert_serializer_sending: assert property (ctrl_sending == (owed != '0));

  cover_serializer_sending_between: cover property (
      ctrl_sending && !pulse && position == '0 ##[1:$] last_bit && own_q == 2'd1
        && followed_has_data_q ##1 !ctrl_sending
  );

  ////////////////////
  // Tracked packet //
  ////////////////////
  // pick is free, so what holds for this packet holds for all of them
  logic followed;
  logic followed_mode_q;
  logic followed_has_data_q;

  // Serial packets still to finish before its header, and its own
  logic [OWED_WIDTH-1:0] ahead_q;
  logic [1:0] own_q;

  // Its bits still to come, the next one lowest
  packet_t to_come_q;
  wire follow = followed || (pick && in_accepted);
  wire followed_mode = followed ? followed_mode_q : packet_mode;
  wire followed_has_data = followed ? followed_has_data_q : in_has_data;
  wire [OWED_WIDTH-1:0] ahead = followed ? ahead_q : owed;
  wire [1:0] own = followed ? own_q : 2'(in_has_data) + 2'(1);
  wire packet_t to_come = followed ? to_come_q : in_bits;
  wire due = follow && ahead == '0;
  wire done = due && last_bit && own == 2'(1);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      followed <= 1'b0;
      followed_mode_q <= 1'b0;
      followed_has_data_q <= 1'b0;
      ahead_q <= '0;
      own_q <= '0;
      to_come_q <= '0;
    end else begin
      followed <= follow && !done;
      followed_mode_q <= followed_mode;
      followed_has_data_q <= followed_has_data;
      ahead_q <= ahead - OWED_WIDTH'(last_bit && !due);
      own_q <= own - 2'(last_bit && due);
      to_come_q <= to_come >> (due && pulse);
    end
  end

  // Lowest bit first, and the data right behind its header. A serial packet
  // lost, repeated, changed or out of order puts another bit in its place.
  assert_serializer_bit_in_turn: assert property (
      due && pulse |-> out_d0 == to_come[0]
  );

  cover_serializer_raw_sent: cover property (done && !followed_mode);

  cover_serializer_header_sent: cover property (
      done && followed_mode && !followed_has_data
  );

  cover_serializer_data_sent: cover property (done && followed_has_data);

  // Mode changes during a packet, which doesn't cut the packet
  cover_serializer_mode_changed: cover property (
      followed && followed_has_data && !packet_mode ##[1:$] done
  );

  // Packet has two serial ones at most, so the serializer's count of them
  // never uses its upper bits. This is for the coverage of that count.
  assert_serializer_inv_two_at_most: assert property (dut.beatCount <= 4'd2);

  ///////////
  // Reset //
  ///////////
  // A packet on the wire is dropped after the first edge in reset. One offered
  // in reset may pass straight through, so the sender must be quiet.
  assert_serializer_reset_low: assert property (disable iff (1'b0)
    rst ##1 !in_valid |-> !pulse && !out_d0);

  cover_serializer_mid_reset: cover property (disable iff (1'b0)
    !rst && position != '0 ##1 rst ##1 !rst && !in_valid);

endmodule

bind SidebandLinkSerializerView sideband_link_serializer_fv u_fv (
  .pick(), .*);
