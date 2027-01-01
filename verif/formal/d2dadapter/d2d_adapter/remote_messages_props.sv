// Assumptions on what the remote and the PHY may send on `pl_cfg`. Any kind of
// packet that the spec defines for the local Adapter can arrive at any time,
// requested or not.

module remote_messages_props
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,

  // RDI is in LinkReset, Disabled or LinkError
  input logic link_down,
  input logic in_linkerror,
  input logic in_retrain,
  input logic inband_pres,

  // Same, or the Link trains
  input logic link_there,

  // Only in Reset do the low pins show that there is no Link
  input logic in_reset,

  // Packet is on `pl_cfg`, and its header is complete in this cycle
  input logic valid_ui,
  input logic header_done,
  input logic rx_done,
  input packet_t rx_packet,
  input logic tx_start,
  input logic tx_open,
  input logic tx_done,
  input packet_t tx_packet,

  // Queued packet can't start, because a credit or the clocks are missing
  input logic tx_held_up
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Build without the other features can't find the end of their packets, so
  // a gap follows the header. After a header with bad parity anything may
  // follow, as its opcode isn't the one that was sent.
  //
  // One good packet with such an opcode may arrive. A second one adds nothing,
  // and without a limit no other packet would ever have to arrive.
  logic odd_kind_seen;
  wire odd_kind = header_done && control_parity_good(rx_packet) &&
    !is_known_opcode(opcode(rx_packet));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) odd_kind_seen <= 1'b0;
    else odd_kind_seen <= odd_kind_seen || odd_kind;
  end

  assume_remote_messages_one_odd_kind_only: assume property (odd_kind |-> !odd_kind_seen);

  cover_remote_messages_odd_kind: cover property (odd_kind ##[1:$] rx_whole);

  assume_remote_messages_unknown_ends: assume property (odd_kind |=> !valid_ui);

  // Only for rules that need the gap after a bad header too
  assume_remote_messages_bad_unknown_ends: assume property (
      header_done && !is_known_opcode(opcode(rx_packet)) |=> !valid_ui
  );

  // Message counts only if it is addressed to this Adapter and has a valid
  // source. Any other may arrive and must have no effect. A request may have
  // any ids, as one with undefined ids has to be refused.
  wire for_us = dstid(rx_packet) == ID_REMOTE_ADAPTER &&
    is_link_source(srcid(rx_packet));
  wire rx_whole = rx_done && parity_good(rx_packet);
  wire message = rx_whole && is_message(opcode(rx_packet)) && for_us &&
    is_adapter_message(rx_packet);

  // Completion may arrive for any tag, requested or not, and with any opcode,
  // status and data. The mailbox has to treat one that doesn't fit as an error.
  localparam int TAGS = 32;
  logic [TAGS-1:0] asked;
  wire tx_asks = tx_done && is_request(opcode(tx_packet));
  wire completion = rx_whole && is_completion(opcode(rx_packet));
  wire stall_completion = status(rx_packet) == STATUS_STALL;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      asked <= '0;
    end else begin
      if (completion && !stall_completion) asked[tag(rx_packet)] <= 1'b0;
      if (tx_asks) asked[tag(tx_packet)] <= 1'b1;
    end
  end

  // Local Physical Layer sends none, as the Adapter never requests a
  // register from it, so each completion here is from the remote
  cover_remote_messages_completion_unasked: cover property (
      completion && !asked[tag(rx_packet)]
  );

  // One link state request at a time, "one outstanding message per Link
  // Management Request". This has no exception for a Retrain, so the open
  // request holds until it is answered, and after that the remote may send
  // another or not.
  //
  // Only the end of the Link ends it, and one that still arrives with no Link
  // present doesn't block a request of the next Link. A request to go down
  // counts as soon as the Link trains.
  logic request_open;
  logic [7:0] request_answer;
  wire rx_request = message && opcode(rx_packet) == OP_MESSAGE &&
    msgcode(rx_packet) == CODE_ADAPTER0_REQ &&
    !(msgsubcode(rx_packet) == SUB_ACTIVE &&
      msginfo(rx_packet) == INFO_STALL);
  wire tx_response = tx_done && opcode(tx_packet) == OP_MESSAGE &&
    msgcode(tx_packet) == CODE_ADAPTER0_RSP &&
    msgsubcode(tx_packet) == request_answer;
  function automatic logic its_link(logic [7:0] sub);
    return !in_reset ||
      (sub inside {SUB_LINKRESET, SUB_DISABLE} ? link_there : inband_pres);
  endfunction
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      request_open <= 1'b0;
      request_answer <= '0;
    end else begin
      request_open <= !link_down &&
        (rx_request && its_link(msgsubcode(rx_packet)) ||
         request_open && its_link(request_answer) && !tx_response);
      if (rx_request) begin
        request_answer <=
          msgsubcode(rx_packet) inside {SUB_L1, SUB_L2} ? SUB_PMNAK :
            msgsubcode(rx_packet);
      end
    end
  end

  assume_remote_messages_one_request: assume property (rx_request |-> !request_open);

  // The remote requests a power state only from Active. A LinkError or a reset
  // has taken it out of Active, and it returns there only once it has the local
  // Active response, "once the Adapter has sent and received the
  // {LinkMgmt.Adapter0.Rsp.Active}". One that it sent before that Link ended
  // may still arrive, as long as no other is open.
  logic untold;
  wire rx_power = rx_request &&
    msgsubcode(rx_packet) inside {SUB_L1, SUB_L2};
  wire tells_active = tx_done && opcode(tx_packet) == OP_MESSAGE &&
    msgcode(tx_packet) == CODE_ADAPTER0_RSP &&
    msgsubcode(tx_packet) == SUB_ACTIVE;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      untold <= 1'b1;
    end else begin
      untold <= in_linkerror ||
        untold && !(tells_active && inband_pres);
    end
  end

  assume_remote_messages_power_from_active: assume property (
      rx_power && inband_pres && !link_down |-> !untold
  );

  cover_remote_messages_power_after_active: cover property (
      $fell(untold) ##[1:8] rx_power && inband_pres && !link_down
  );

  // The same for its request to insert parity, which the Adapter refuses. The
  // exchange is "while the Adapter LSMs are in Retrain or L1", and both follow
  // Active. Even if parity is set up as the Link comes up, "software must
  // trigger Link Retrain for the feature to take effect".
  //
  // Link has at most one open request, also across a Retrain, as the Adapter
  // that sends it "must not request Retrain exit to local RDI until a response
  // for this request has been received".
  logic parity_open;
  wire rx_parity = message && opcode(rx_packet) == OP_MESSAGE &&
    msgcode(rx_packet) == CODE_PARITY_REQ;
  wire tx_parity = tx_done && opcode(tx_packet) == OP_MESSAGE &&
    msgcode(tx_packet) == CODE_PARITY_RSP;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      parity_open <= 1'b0;
    end else begin
      parity_open <= inband_pres &&
        (rx_parity || parity_open && !tx_parity);
    end
  end

  assume_remote_messages_one_parity: assume property (rx_parity |-> !parity_open);

  assume_remote_messages_parity_after_active: assume property (
      rx_parity && inband_pres && !link_down |-> !untold
  );

  cover_remote_messages_parity_in_retrain: cover property (
      rx_parity && in_retrain && !untold
      ##1 (parity_open && inband_pres && !link_down)[*1:$] ##0 tx_parity
  );

endmodule
