// Rules for what the Physical Layer's own blocks send to the sideband. Each
// sending block proves them, and the block that receives the words assumes
// them.

module phy_message_props
  import sideband_packet_pkg::*;
#(
  parameter bit SENDER_IS_DUT = 1'b1,

  // Modes the block sends in
  parameter bit HAS_PACKET = 1'b1,
  parameter bit HAS_RAW = 1'b1
) (
  input logic clk,
  input logic rst,

  // 0 is RAW mode, from RESET to the end of SBINIT
  input logic packet_mode,

  // Word is valid now. A sender that shows its word only in the cycle in
  // which it is taken, as SBINIT does, connects the handshake here.
  input logic valid,
  input packet_t word
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire link_message = is_message(opcode(word)) &&
    srcid(word) == ID_PHY && dstid(word) == ID_REMOTE_PHY;

  // Only messages of the local Physical Layer for the remote's Physical Layer
  property p_packet_is_link_message; valid && packet_mode |->
      link_message; endproperty

  // In RAW mode a word is one serial packet, the pattern or a short message
  property p_raw_word_is_pattern_or_message;
    valid && !packet_mode |-> word == packet_t'(SBINIT_PATTERN) ||
      link_message && !has_data(opcode(word));
  endproperty

  if (HAS_PACKET) begin : g_packet
    if (SENDER_IS_DUT) begin : g_sender
      assert_phy_message_packet_is_link_message: assert property (
          p_packet_is_link_message
      );
    end else begin : g_receiver
      assume_phy_message_packet_is_link_message: assume property (
          p_packet_is_link_message
      );
    end
  end
  if (HAS_RAW) begin : g_raw
    if (SENDER_IS_DUT) begin : g_sender
      assert_phy_message_raw_word_is_pattern_or_message: assert property (
          p_raw_word_is_pattern_or_message
      );
    end else begin : g_receiver
      assume_phy_message_raw_word_is_pattern_or_message: assume property (
          p_raw_word_is_pattern_or_message
      );
    end
  end

endmodule

// Words given to the sideband may still wait there when SBINIT ends. A pattern
// word sent as a packet would take the next message as its data, so at least as
// many of the last words as can wait behind this port are messages. SBINIT ends
// with three of its own messages, {SBINIT Out of Reset}, the done request and
// the done response. The only way back to RAW mode is through RESET, which
// starts with nothing waiting.
module phy_pattern_end_props
  import sideband_packet_pkg::*;
#(
  parameter bit SENDER_IS_DUT = 1'b1,
  parameter int MAX_WORDS_HELD = 2
) (
  input logic clk,
  input logic rst,
  input logic packet_mode,
  input logic taken,
  input packet_t word
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic packet_mode_q;

  // Which of the last words were a pattern, the newest first
  logic [MAX_WORDS_HELD-1:0] was_pattern;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      packet_mode_q <= 1'b0;
      was_pattern <= '0;
    end else begin
      packet_mode_q <= packet_mode;
      if (taken) begin
        was_pattern <= MAX_WORDS_HELD'({was_pattern,
                                    word == packet_t'(SBINIT_PATTERN)});
      end
    end
  end
  property p_last_raw_words_are_messages;
    packet_mode && !packet_mode_q |-> was_pattern == '0;
  endproperty

  if (SENDER_IS_DUT) begin : g_sender
    assert_phy_message_last_raw_words_are_messages: assert property (
        p_last_raw_words_are_messages
    );
  end else begin : g_receiver
    assume_phy_message_last_raw_words_are_messages: assume property (
        p_last_raw_words_are_messages
    );
  end

  cover_phy_message_raw_to_packet_mode: cover property (
      packet_mode && !packet_mode_q
  );

  cover_phy_message_packet_to_raw_mode: cover property (
      !packet_mode && packet_mode_q
  );

endmodule

// Link cannot wait, so the Physical Layer takes each offered word soon. If
// one waits longer, the words behind it stall the Receiver of the Link.
module phy_taken_props #(
  parameter bit RECEIVER_IS_DUT = 1'b1,

  // Maximum cycles for which a word waits. With 0 it is taken immediately.
  parameter int MAX_WAIT_CYCLES = 1
) (
  input logic clk,
  input logic rst,
  input logic valid,
  input logic ready
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int WAIT_WIDTH = $clog2(MAX_WAIT_CYCLES + 2);
  logic [WAIT_WIDTH-1:0] wait_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) wait_cycles <= '0;
    else if (!valid || ready) wait_cycles <= '0;
    else if (wait_cycles != WAIT_WIDTH'(MAX_WAIT_CYCLES)) begin
      wait_cycles <= wait_cycles + 1'b1;
    end
  end
  property p_accepted_within_limit;
    valid && wait_cycles == WAIT_WIDTH'(MAX_WAIT_CYCLES) |-> ready;
  endproperty

  if (RECEIVER_IS_DUT) begin : g_receiver
    assert_phy_message_accepted_within_limit: assert property (
        p_accepted_within_limit
    );
  end else begin : g_sender
    assume_phy_message_accepted_within_limit: assume property (
        p_accepted_within_limit
    );
  end

  cover_phy_message_accepted_within_limit: cover property (valid && ready);

endmodule
