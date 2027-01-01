// Checks that the Adapter sends only messages that it may send, with correct
// fields.

module adapter_messages_fv
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic tx_done,
  input packet_t tx_packet,
  input logic tx_parity_error
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire message = tx_done && opcode(tx_packet) == OP_MESSAGE;
  wire message_64 = tx_done && opcode(tx_packet) == OP_MESSAGE_64;
  wire [7:0] code = msgcode(tx_packet);
  wire [7:0] sub = msgsubcode(tx_packet);
  wire [63:0] caps = data(tx_packet);

  ///////////////////
  // Message kinds //
  ///////////////////
  // The Adapter sends link state requests except L1 and L2, their responses,
  // credits and the refusal of the parity feature. It never sends a message for
  // a second stack, for the Physical Layers or for an error.
  localparam int MAX_CREDITS_BACK = 4;

  assert_adapter_messages_message_code_known: assert property (
      message |-> code inside {CODE_NOP, CODE_ADAPTER0_REQ, CODE_ADAPTER0_RSP,
                               CODE_PARITY_RSP}
  );

  assert_adapter_messages_request_subcode_known: assert property (
      message && code == CODE_ADAPTER0_REQ |->
        sub inside {SUB_ACTIVE, SUB_LINKRESET, SUB_DISABLE}
  );

  assert_adapter_messages_resp_subcode_known: assert property (
      message && code == CODE_ADAPTER0_RSP |->
        sub inside {SUB_ACTIVE, SUB_PMNAK, SUB_LINKRESET, SUB_DISABLE}
  );

  // Parity insertion isn't built here, so a request for it is never accepted
  assert_adapter_messages_parity_nak: assert property (
      message && code == CODE_PARITY_RSP |-> sub == SUB_PARITY_NAK
  );

  // Only a Retimer uses the Stall forms
  assert_adapter_messages_msginfo_regular: assert property (
      message && code != CODE_NOP |-> msginfo(tx_packet) == INFO_REGULAR
  );

  assert_adapter_messages_nop_returns_legal_credits: assert property (
      message && code == CODE_NOP |-> sub == '0 &&
        msginfo(tx_packet) inside {[1:MAX_CREDITS_BACK]}
  );

  // The only message with data is the one with the local capabilities
  assert_adapter_messages_data_kind: assert property (
      message_64 |-> code == CODE_ADV_CAP && sub == SUB_CAP_ADAPTER &&
        msginfo(tx_packet) == INFO_REGULAR
  );

  cover_adapter_messages_request_active: cover property (
      message && code == CODE_ADAPTER0_REQ && sub == SUB_ACTIVE
  );

  cover_adapter_messages_request_linkreset: cover property (
      message && code == CODE_ADAPTER0_REQ && sub == SUB_LINKRESET
  );

  cover_adapter_messages_request_disable: cover property (
      message && code == CODE_ADAPTER0_REQ && sub == SUB_DISABLE
  );

  cover_adapter_messages_response_active: cover property (
      message && code == CODE_ADAPTER0_RSP && sub == SUB_ACTIVE
  );

  cover_adapter_messages_response_pmnak: cover property (
      message && code == CODE_ADAPTER0_RSP && sub == SUB_PMNAK
  );

  cover_adapter_messages_response_linkreset: cover property (
      message && code == CODE_ADAPTER0_RSP && sub == SUB_LINKRESET
  );

  cover_adapter_messages_response_disable: cover property (
      message && code == CODE_ADAPTER0_RSP && sub == SUB_DISABLE
  );

  ///////////////////
  // Common fields //
  ///////////////////
  assert_adapter_messages_source_and_destination_ids: assert property (
      message || message_64 |-> srcid(tx_packet) == ID_ADAPTER &&
        dstid(tx_packet) == ID_REMOTE_ADAPTER
  );

  // Reserved bits of both header words
  assert_adapter_messages_reserved_bits_low: assert property (
      message || message_64 |-> tx_packet[13:5] == '0 &&
        tx_packet[28:22] == '0 && tx_packet[61:59] == '0
  );

  assert_adapter_messages_parity_correct: assert property (
      message || message_64 |-> !tx_parity_error
  );

  /////////////////////////////
  // Advertised capabilities //
  /////////////////////////////
  // DP and UP may have any value, and the exchange checks Raw Format
  localparam int CAP_DP = 21, CAP_UP = 22;
  localparam logic [63:0] OPEN_CAPS = 64'b1 << CAP_RAW_FORMAT |
    64'b1 << CAP_STREAMING | 64'b1 << CAP_DP | 64'b1 << CAP_UP;

  // Adapter is Stack 0, and no other capability of the list is built
  assert_adapter_messages_advertised_caps_only_built: assert property (
      message_64 |-> (caps & ~OPEN_CAPS) == 64'b1 << CAP_STACK0
  );

  assert_adapter_messages_caps_streaming: assert property (
      message_64 && caps[CAP_RAW_FORMAT] |-> caps[CAP_STREAMING]
  );

endmodule
