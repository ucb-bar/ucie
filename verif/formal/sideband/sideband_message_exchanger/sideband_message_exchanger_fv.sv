// Checks one side of a training handshake, which sends one message and waits
// for one until both are done or clear restarts it.

module sideband_message_exchanger_fv
  import verif_cfg_pkg::*, sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic req_valid,
  input logic [MSG_W-1:0] req_bits,
  input logic rxRefBitPattern_valid,
  input logic [7:0] rxRefBitPattern_bits_2,
  input logic [7:0] rxRefBitPattern_bits_1,
  input opcode_t rxRefBitPattern_bits_0,
  input logic resp_valid,
  input logic [MSG_W-1:0] resp_bits,
  input logic msgSent,
  input logic msgReceived,
  input logic exchDone,
  input logic clear,
  input logic sbLaneIo_tx_ready,
  input logic sbLaneIo_tx_valid,
  input logic [MSG_W-1:0] sbLaneIo_tx_bits_data,
  input logic sbLaneIo_rx_ready,
  input logic sbLaneIo_rx_valid,
  input logic [MSG_W-1:0] sbLaneIo_rx_bits_data
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  ////////////////////
  // Exchange state //
  ////////////////////
  wire message_sent = sbLaneIo_tx_valid && sbLaneIo_tx_ready;
  wire message_accepted = sbLaneIo_rx_valid && sbLaneIo_rx_ready;
  logic sent_since_clear, received_since_clear;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      sent_since_clear <= 1'b0;
      received_since_clear <= 1'b0;
    end else begin
      sent_since_clear <= !clear && (sent_since_clear || message_sent);
      received_since_clear <= !clear && (received_since_clear || message_accepted);
    end
  end

  /////////////////////////
  // Transmitted message //
  /////////////////////////
  assert_message_exchanger_sent_message_matches_request: assert property (
      sbLaneIo_tx_valid |-> req_valid && sbLaneIo_tx_bits_data == req_bits
  );

  assert_message_exchanger_message_sent_once: assert property (
      sbLaneIo_tx_valid |-> !sent_since_clear
  );

  assert_message_exchanger_message_offered: assert property (
      req_valid && !sent_since_clear && !clear |->
        s_eventually (sbLaneIo_tx_valid || !req_valid || clear)
  );

  assert_message_exchanger_sent_flag_set: assert property (sent_since_clear |-> msgSent);

  assert_message_exchanger_sent_flag_only_after_send: assert property (
      msgSent |-> sent_since_clear || message_sent
  );

  cover_message_exchanger_message_sent_after_stall: cover property (
      sbLaneIo_tx_valid && !sbLaneIo_tx_ready ##[1:$] message_sent
  );

  //////////////////////
  // Received message //
  //////////////////////
  // MsgInfo and the ids are not compared, because the user of the exchanger
  // checks them
  wire packet_t offered_packet = sbLaneIo_rx_bits_data;
  wire is_expected_message = rxRefBitPattern_valid &&
    opcode(offered_packet) == rxRefBitPattern_bits_0 &&
    msgcode(offered_packet) == rxRefBitPattern_bits_1 &&
    msgsubcode(offered_packet) == rxRefBitPattern_bits_2;

  // Ready without a valid packet would accept the next packet, whatever it is
  assert_message_exchanger_ready_only_with_valid: assert property (
      sbLaneIo_rx_ready |-> sbLaneIo_rx_valid
  );

  assert_message_exchanger_only_expected_message_accepted: assert property (
      message_accepted |-> is_expected_message
  );

  assert_message_exchanger_message_accepted_once: assert property (
      message_accepted |-> !received_since_clear
  );

  assert_message_exchanger_expected_message_accepted_immediately: assert property (
      sbLaneIo_rx_valid && is_expected_message && !received_since_clear && !clear |->
        sbLaneIo_rx_ready
  );

  assert_message_exchanger_received_flag_set: assert property (
      received_since_clear |-> msgReceived
  );

  assert_message_exchanger_received_flag_only_after_accept: assert property (
      msgReceived |-> received_since_clear || message_accepted
  );

  // Packet is not stored, so the user has to read it in that cycle
  assert_message_exchanger_response_valid_when_accepted: assert property (
      message_accepted |-> resp_valid
  );

  assert_message_exchanger_response_valid_only_when_accepted: assert property (
      resp_valid |-> message_accepted
  );

  assert_message_exchanger_response_matches_message: assert property (
      resp_valid |-> resp_bits == sbLaneIo_rx_bits_data
  );

  cover_message_exchanger_other_message_not_accepted: cover property (
      sbLaneIo_rx_valid && rxRefBitPattern_valid && !is_expected_message
  );

  cover_message_exchanger_second_message_not_accepted: cover property (
      sbLaneIo_rx_valid && is_expected_message && received_since_clear
  );

  ///////////////////////////////////
  // Exchange end, in either order //
  ///////////////////////////////////
  assert_message_exchanger_done_after_both: assert property (
      sent_since_clear && received_since_clear |-> exchDone
  );

  assert_message_exchanger_done_only_after_both: assert property (
      exchDone |-> (sent_since_clear || message_sent) && (received_since_clear || message_accepted)
  );

  cover_message_exchanger_sent_before_received: cover property (
      sent_since_clear && !received_since_clear ##[1:$] sent_since_clear && received_since_clear
  );

  cover_message_exchanger_received_before_sent: cover property (
      !sent_since_clear && received_since_clear ##[1:$] sent_since_clear && received_since_clear
  );

  cover_message_exchanger_second_exchange_after_clear: cover property (
      sent_since_clear && received_since_clear && clear ##[1:$] sent_since_clear &&
        received_since_clear
  );

  /////////////////////
  // Clear and reset //
  /////////////////////
  // Both restart the exchange at the next edge, and a new one may begin at once
  assert_message_exchanger_flags_low_after_reset: assert property (disable iff (1'b0)
    rst ##1 !message_sent && !message_accepted |-> !msgSent && !msgReceived && !exchDone);

  assert_message_exchanger_flags_low_after_clear: assert property (
      clear ##1 !message_sent && !message_accepted |-> !msgSent && !msgReceived && !exchDone
  );

  cover_message_exchanger_reset_during_exchange: cover property (disable iff (1'b0)
    !rst && sent_since_clear && !received_since_clear ##1 rst ##1 !rst && !message_sent &&
      !message_accepted);

  cover_message_exchanger_send_after_clear_with_send: cover property (
      clear && message_sent ##1 message_sent
  );

endmodule

bind SidebandMessageExchangerView sideband_message_exchanger_fv u_fv (.*);
