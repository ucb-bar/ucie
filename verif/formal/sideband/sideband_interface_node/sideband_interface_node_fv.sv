// Checks SidebandInterfaceNode as the RDI end of the sideband. txOut is pl_cfg,
// rxIn is lp_cfg, txCreditReturn is lp_cfg_crd and rxCreditReturn is
// pl_cfg_crd. txIn and rxOut connect to the switch. urRegAccess is high while
// the LTSM is in RESET or SBINIT, when the PHY may answer the register accesses
// of the Adapter itself. It assumes an Adapter that follows the RDI rules and a
// switch that accepts packets while the link is open.

module sideband_interface_node_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic txIn_valid,
  input logic txIn_ready,
  input logic [127:0] txIn_bits,
  input logic flushRequesterRegAccess,
  input logic flushCompleterRegAccess,
  input logic flushTxMessages,
  input logic txMessageNext_valid,
  input logic [63:0] txMessageNext_bits,
  input logic txMessageDrop,
  input logic urRegAccess,
  input logic rxOut_valid,
  input logic rxOut_ready,
  input logic [127:0] rxOut_bits,
  input logic txOut_valid,
  input logic [NC-1:0] txOut_bits,
  input logic txPacketCommit_valid,
  input logic [127:0] txPacketCommit_bits,
  input logic txPacketLeft_valid,
  input logic [63:0] txPacketLeft_bits,
  input logic txHold,
  input logic txPending,
  input logic txCreditReturn,
  input logic rxIn_valid,
  input logic [NC-1:0] rxIn_bits,
  input logic rxArrived_valid,
  input logic [127:0] rxArrived_bits,
  input logic rxCreditReturn,
  input logic sbParityErr,
  input logic sbParityErrEvent,
  input logic rxPriorityQueuesFull,

  // Flags of the packet whose header starts in this cycle, which only the
  // Adapter has. They mean that its CP is wrong, that it has data, and that it
  // is a completion.
  input logic rx_has_bad_header_parity,
  input logic rx_intended_with_data,
  input logic rx_intended_as_completion,

  // Link side accepts packets for the remote. The input is free, as only
  // the channel around the node determines it.
  input logic is_link_open
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Packets (Table 7-1). A packet is a 64 bit header and, for the opcodes with
  // data, 64 bits of data, each sent in 64/NC phases.
  // ==========================================================================
  localparam int HEADER_PHASES = 64 / NC;

  // One spare bit, so that a count never wraps where a proof depends on it
  localparam int CREDIT_COUNT_WIDTH = $clog2(CREDITS + 1) + 1;

  function automatic logic has_data(logic [4:0] packet_opcode);
    return packet_opcode inside {
      5'b00001, 5'b00011, 5'b00101, 5'b01001, 5'b01011,
      5'b01101, 5'b10001, 5'b11000, 5'b11001, 5'b11011};
  endfunction
  function automatic logic has_32b_data(logic [4:0] packet_opcode);
    return packet_opcode inside {5'b00001, 5'b00011, 5'b00101, 5'b10001};
  endfunction
  function automatic logic is_completion(logic [4:0] packet_opcode);
    return packet_opcode inside {5'b10000, 5'b10001, 5'b11001};
  endfunction
  function automatic logic is_message(logic [4:0] packet_opcode);
    return packet_opcode inside {5'b10010, 5'b11011};
  endfunction
  function automatic logic is_request(logic [4:0] packet_opcode);
    return packet_opcode inside {
      5'b00000, 5'b00001, 5'b00010, 5'b00011, 5'b00100, 5'b00101,
      5'b01000, 5'b01001, 5'b01010, 5'b01011, 5'b01100, 5'b01101};
  endfunction

  // Opcodes that this controller implements. Management Transport and
  // priority packets are not among them.
  function automatic logic is_supported_opcode(logic [4:0] packet_opcode);
    return is_request(packet_opcode) || is_completion(packet_opcode) ||
      packet_opcode inside {5'b10010, 5'b11011};
  endfunction

  // dstid[2] marks a request that the remote die terminates
  function automatic logic is_remote_request(logic [127:0] packet_bits);
    return is_request(packet_bits[4:0]) && packet_bits[58];
  endfunction
  function automatic int unsigned packet_phases(logic [4:0] packet_opcode);
    return has_data(packet_opcode) ? 2 * HEADER_PHASES : HEADER_PHASES;
  endfunction

  // pl_cfg. Phases are sent back to back, low bits first, the header before the
  // data.
  // ==========================================================================
  logic [2:0] tx_phase;
  logic [4:0] tx_opcode_q;
  logic [127:0] tx_partial_packet;
  wire tx_first_phase = txOut_valid && tx_phase == 0;
  wire [4:0] tx_opcode = tx_first_phase ? txOut_bits[4:0] : tx_opcode_q;
  wire tx_last_phase = txOut_valid && tx_phase == packet_phases(tx_opcode) - 1;
  always_ff @(posedge clk) begin
    if (rst) begin
      tx_phase <= '0;
      tx_opcode_q <= '0;
      tx_partial_packet <= '0;
    end else if (txOut_valid) begin
      tx_phase <= tx_last_phase ? '0 : tx_phase + 1'b1;
      tx_opcode_q <= tx_opcode;
      if (tx_last_phase) tx_partial_packet <= '0;
      else tx_partial_packet[tx_phase * NC +: NC] <= txOut_bits;
    end
  end
  wire [127:0] tx_packet =
    tx_partial_packet | 128'(txOut_bits) << (tx_phase * NC);

  // The switch offers only packets with supported opcodes
  assume_interface_node_tx_in_opcode_supported: assume property (
      txIn_valid |-> is_supported_opcode(txIn_bits[4:0])
  );

  assert_interface_node_tx_phases_without_gap: assert property (
      tx_phase != 0 |-> txOut_valid
  );

  assert_interface_node_tx_opcode_supported: assert property (
      tx_first_phase |-> is_supported_opcode(txOut_bits[4:0])
  );

  // For a 32 bit payload the upper 32 bits are 0 on the transfer, whatever
  // value the remote sent there
  assert_interface_node_tx_upper_half_of_32b_data_zero: assert property (
      tx_last_phase && has_32b_data(tx_opcode) |-> tx_packet[127:96] == '0
  );

  // CP covers the header and DP the data. DP is 0 for a packet without data.
  assert_interface_node_tx_control_parity_correct: assert property (
      tx_last_phase |-> tx_packet[62] == ^tx_packet[61:0]
  );

  assert_interface_node_tx_data_parity_correct: assert property (
      tx_last_phase |-> tx_packet[63] ==
        (has_data(tx_opcode) ? ^tx_packet[127:64] : 1'b0)
  );

  // Switch is notified when the first and when the last phase of a packet
  // is sent. The Adapter treats the second notification as sent, so it must not
  // be early.
  assert_interface_node_committed_packet_starts: assert property (
      txPacketCommit_valid |=> tx_first_phase
  );

  assert_interface_node_started_packet_was_committed: assert property (
      tx_first_phase |-> $past(txPacketCommit_valid)
  );

  // CP and DP are computed after the commit
  localparam logic [127:0] PARITY_BITS_MASK = 128'b11 << 62;
  logic [127:0] committed_packet_q;
  always_ff @(posedge clk) begin
    if (rst) committed_packet_q <= '0;
    else if (txPacketCommit_valid) committed_packet_q <= txPacketCommit_bits;
  end

  assert_interface_node_packet_matches_committed_packet: assert property (
      tx_last_phase |-> (tx_packet | PARITY_BITS_MASK) ==
        ((has_data(tx_opcode) ? committed_packet_q :
          128'(committed_packet_q[63:0])) |
         PARITY_BITS_MASK)
  );

  assert_interface_node_left_valid_at_last_phase: assert property (
      txPacketLeft_valid == tx_last_phase
  );

  assert_interface_node_left_header_matches_packet: assert property (
      tx_last_phase |-> (txPacketLeft_bits | PARITY_BITS_MASK[63:0]) ==
        (tx_packet[63:0] | PARITY_BITS_MASK[63:0])
  );

  cover_interface_node_tx_packet_with_data: cover property (
      tx_last_phase && has_data(tx_opcode)
  );

  cover_interface_node_tx_packets_back_to_back: cover property (
      tx_last_phase ##1 tx_first_phase
  );

  // Credits on pl_cfg. The Adapter advertises CREDITS and returns only credits
  // that were used. A completion needs none.
  // ==========================================================================
  logic [CREDIT_COUNT_WIDTH-1:0] tx_credits_available;
  wire tx_credit_used = tx_first_phase && !is_completion(txOut_bits[4:0]);
  always_ff @(posedge clk) begin
    if (rst) begin
      tx_credits_available <= CREDIT_COUNT_WIDTH'(CREDITS);
    end else begin
      tx_credits_available <=
        tx_credits_available - CREDIT_COUNT_WIDTH'(tx_credit_used) +
          CREDIT_COUNT_WIDTH'(txCreditReturn);
    end
  end

  // In the width of the counter the difference would wrap with no credit
  // available, and hide a node that uses the credit returned in that same clock
  // cycle
  assume_interface_node_tx_credit_return_not_excessive: assume property (
      txCreditReturn |->
        int'(tx_credits_available) < CREDITS + int'(tx_credit_used)
  );

  assert_interface_node_tx_credit_available_when_used: assert property (
      tx_credit_used |-> tx_credits_available != 0
  );

  cover_interface_node_tx_completion_without_credit: cover property (
      tx_first_phase && is_completion(txOut_bits[4:0]) &&
        tx_credits_available == 0
  );

  cover_interface_node_tx_no_credit_available: cover property (
      tx_credits_available == 0
  );

  cover_interface_node_tx_credit_return_with_none_available: cover property (
      tx_credits_available == 0 && txCreditReturn
  );

  // Clocks of the Adapter. txHold is low only while lp_clk_ack is asserted,
  // and the RDI controller keeps the clocks running while txPending is
  // asserted. So txHold rises only with nothing pending, and pl_cfg_vld and
  // pl_cfg_crd are asserted only to an ungated Adapter.
  // ==========================================================================
  assume_interface_node_tx_hold_rises_only_when_idle: assume property (
      txHold && !$past(txHold) |-> !$past(txPending)
  );

  assert_interface_node_tx_pending_while_sending: assert property (
      txOut_valid |-> txPending
  );

  assert_interface_node_no_phase_while_held: assert property (
      txOut_valid |-> !txHold
  );

  assert_interface_node_no_credit_return_while_held: assert property (
      rxCreditReturn |-> !txHold
  );

  cover_interface_node_tx_hold_rises: cover property (
      txHold && !$past(txHold)
  );

  logic rst_q;
  always_ff @(posedge clk) rst_q <= rst;

  assert_interface_node_outputs_low_after_reset: assert property (
      disable iff (1'b0)
      rst_q && !rst |-> !txOut_valid && !rxCreditReturn
  );

  // lp_cfg. The Adapter sends the phases of a packet back to back, only packets
  // with supported opcodes, and a packet that needs a credit only with one
  // available. A header can arrive with a wrong CP. No field of it is reliable
  // then, which includes the opcode and thus the length.
  // The node can only derive the length of such a packet from the opcode
  // received, and an unsupported opcode gives none. After a wrong length the
  // phases are read with lost framing until the next gap, and no rule applies
  // to what is read there.
  logic rx_framing_lost;
  wire rx_phase_accepted = rxIn_valid && !rx_framing_lost;
  logic [2:0] rx_phase;
  logic [4:0] rx_opcode_q;
  logic [127:0] rx_partial_packet;
  logic header_parity_is_bad_q, intended_with_data_q;
  wire rx_first_phase = rx_phase_accepted && rx_phase == 0;
  wire [4:0] rx_opcode = rx_first_phase ? rxIn_bits[4:0] : rx_opcode_q;
  wire header_parity_is_bad =
    rx_first_phase ? rx_has_bad_header_parity : header_parity_is_bad_q;
  wire intended_with_data =
    rx_first_phase ? rx_intended_with_data : intended_with_data_q;
  wire rx_last_phase =
    rx_phase_accepted && rx_phase == packet_phases(rx_opcode) - 1;
  wire rx_last_header_phase =
    rx_phase_accepted && rx_phase == HEADER_PHASES - 1;
  wire bad_header_received = rx_last_header_phase && header_parity_is_bad;
  wire rx_framing_error = bad_header_received &&
    (!is_supported_opcode(rx_opcode) ||
      intended_with_data != has_data(rx_opcode));
  always_ff @(posedge clk) begin
    if (rst) begin
      rx_framing_lost <= 1'b0;
      rx_phase <= '0;
      rx_opcode_q <= '0;
      rx_partial_packet <= '0;
      header_parity_is_bad_q <= 1'b0;
      intended_with_data_q <= 1'b0;
    end else begin
      rx_framing_lost <= rx_framing_error || rx_framing_lost && rxIn_valid;
      if (rx_phase_accepted) begin
        rx_phase <= rx_last_phase || rx_framing_error ? '0 : rx_phase + 1'b1;
        rx_opcode_q <= rx_opcode;
        header_parity_is_bad_q <= header_parity_is_bad;
        intended_with_data_q <= intended_with_data;
        if (rx_last_phase || rx_framing_error) rx_partial_packet <= '0;
        else rx_partial_packet[rx_phase * NC +: NC] <= rxIn_bits;
      end
    end
  end
  wire [127:0] rx_received_bits =
    rx_partial_packet | 128'(rxIn_bits) << (rx_phase * NC);

  // 64 bits of data are always sent, so a packet without data has no upper half
  wire [127:0] rx_packet = has_data(rx_opcode) ? rx_received_bits :
    {64'b0, rx_received_bits[63:0]};

  assume_interface_node_rx_phases_without_gap: assume property (
      rx_phase != 0 |-> rxIn_valid
  );

  assume_interface_node_rx_opcode_supported: assume property (
      rx_first_phase && !rx_has_bad_header_parity |->
        is_supported_opcode(rxIn_bits[4:0])
  );

  assume_interface_node_rx_bad_parity_flag_matches_header: assume property (
      rx_last_header_phase |->
        header_parity_is_bad ==
          (rx_received_bits[62] != ^rx_received_bits[61:0])
  );

  // Adapter uses a credit according to the packet it sent. The node can
  // only use the opcode it received, and rx_credits_available counts by that
  // opcode.
  logic [CREDIT_COUNT_WIDTH-1:0] rx_credits_available;
  wire rx_credit_used = rx_first_phase && !is_completion(rxIn_bits[4:0]);
  always_ff @(posedge clk) begin
    if (rst) begin
      rx_credits_available <= CREDIT_COUNT_WIDTH'(CREDITS);
    end else begin
      rx_credits_available <=
        rx_credits_available - CREDIT_COUNT_WIDTH'(rx_credit_used) +
          CREDIT_COUNT_WIDTH'(rxCreditReturn);
    end
  end
  logic [CREDIT_COUNT_WIDTH-1:0] adapter_credits_available;
  wire adapter_credit_used = rx_first_phase &&
    !(rx_has_bad_header_parity ? rx_intended_as_completion :
      is_completion(rxIn_bits[4:0]));
  always_ff @(posedge clk) begin
    if (rst) adapter_credits_available <= CREDIT_COUNT_WIDTH'(CREDITS);
    else if (adapter_credits_available != '1 || adapter_credit_used) begin
      adapter_credits_available <=
        adapter_credits_available - CREDIT_COUNT_WIDTH'(adapter_credit_used) +
          CREDIT_COUNT_WIDTH'(rxCreditReturn);
    end
  end

  assume_interface_node_adapter_credit_available_when_used: assume property (
      adapter_credit_used |-> adapter_credits_available != 0
  );

  // Set when a phase is read with lost framing. Also set when a completion with
  // a wrong CP was received as a packet that needs a credit, and the Adapter
  // then used the credit returned for it with no space in the node. The parity
  // error report has already moved the RDI toward LinkError by then, and the
  // contents of the node are undefined until its next reset.
  logic rx_state_unknown_q;
  wire rx_state_unknown = rx_state_unknown_q || rx_framing_lost && rxIn_valid ||
    rx_credit_used && rx_credits_available == 0;
  always_ff @(posedge clk) begin
    if (rst) rx_state_unknown_q <= 1'b0;
    else rx_state_unknown_q <= rx_state_unknown;
  end
  wire rx_checks_disabled = rst || rx_state_unknown;

  cover_interface_node_rx_framing_lost: cover property (disable iff (rst)
    rx_framing_lost && rxIn_valid);

  cover_interface_node_rx_credit_used_with_none_available: cover property (
      disable iff (rst)
      !rx_state_unknown_q && rx_credit_used && rx_credits_available == 0
  );

  // Many rules are disabled from then on, so only a header with a wrong CP may
  // cause this state. The flag is set in the first phase of the packet, where
  // the credit is used, and
  // assume_interface_node_rx_bad_parity_flag_matches_header makes the CP of
  // that packet wrong. A design that returns one credit too many fails
  // assert_interface_node_credit_return_not_excessive before that.
  logic bad_parity_seen_q;
  wire bad_parity_seen =
    bad_parity_seen_q || rx_first_phase && rx_has_bad_header_parity;
  always_ff @(posedge clk) begin
    if (rst) bad_parity_seen_q <= 1'b0;
    else bad_parity_seen_q <= bad_parity_seen;
  end

  assert_interface_node_unknown_state_only_after_bad_parity: assert property (
      rx_state_unknown |-> bad_parity_seen
  );

  // pl_cfg_crd returns no more credits than were used, and all of them are
  // returned once the packets are sent
  assert_interface_node_credit_return_not_excessive: assert property (
      disable iff (rx_checks_disabled)
      rxCreditReturn |->
        rx_credits_available -
          CREDIT_COUNT_WIDTH'(rx_credit_used) < CREDIT_COUNT_WIDTH'(CREDITS)
  );

  // Switch accepts what is offered while the link is open, and drops or
  // answers it while the remote is unreachable. Between the two the training
  // logic has frozen the link, and nothing is assumed for a packet that needs
  // the link. A request for the local die does not need it.
  wire local_request_offered =
    is_request(rxOut_bits[4:0]) && !is_remote_request(rxOut_bits);
  wire is_link_frozen = !is_link_open && !urRegAccess;

  // Offered packet has to wait until the link opens
  wire rx_blocked_by_frozen_link =
    is_link_frozen && rxOut_valid && !local_request_offered;

  assume_interface_node_link_open_only_in_reach: assume property (
      is_link_open |-> !urRegAccess
  );

  assume_interface_node_link_closes_before_remote_unreachable: assume property (
      is_link_open |=> !urRegAccess
  );

  assume_interface_node_rx_out_accepted_while_link_open: assume property (
      is_link_open && rxOut_valid |->
        s_eventually (rxOut_ready || !rxOut_valid || !is_link_open)
  );

  assume_interface_node_rx_out_accepted_while_unreachable: assume property (
      urRegAccess && rxOut_valid |->
        s_eventually (rxOut_ready || !rxOut_valid || !urRegAccess)
  );

  assume_interface_node_rx_out_local_request_accepted: assume property (
      rxOut_valid && local_request_offered |->
        s_eventually (rxOut_ready || !rxOut_valid || !local_request_offered)
  );

  // Flush inputs serve the Adapter's ends of the sideband. The PHY isn't
  // allowed to drop the packets it carries, so it keeps them low.
  assume_interface_node_no_flush_requested: assume property (
      !flushRequesterRegAccess && !flushCompleterRegAccess && !flushTxMessages
  );

  assume_interface_node_hold_ends: assume property (s_eventually !txHold);

  // Clocks of the Adapter start only while txPending requests them, and a
  // credit has to be returned just as a packet has to be sent. So txPending is
  // asserted from the cycle after a packet leaves the node until its credit is
  // returned. This includes the credit of a dropped packet. With no packet
  // arriving and none offered for a few cycles, every credit in use has its
  // return pending.
  localparam int CREDIT_SETTLE_CYCLES = 4;
  localparam int SETTLE_COUNT_WIDTH = $clog2(CREDIT_SETTLE_CYCLES + 1);
  logic [CREDIT_COUNT_WIDTH-1:0] credit_returns_pending_q;
  logic [SETTLE_COUNT_WIDTH-1:0] rx_idle_cycles;
  wire rx_credited_packet_sent =
    rxOut_valid && rxOut_ready && !is_completion(rxOut_bits[4:0]);
  wire [CREDIT_COUNT_WIDTH:0] credit_returns_pending =
    credit_returns_pending_q +
      (CREDIT_COUNT_WIDTH + 1)'(rx_credited_packet_sent);
  always_ff @(posedge clk) begin
    if (rst) begin
      credit_returns_pending_q <= '0;
      rx_idle_cycles <= '0;
    end else begin
      credit_returns_pending_q <= CREDIT_COUNT_WIDTH'(credit_returns_pending -
        (CREDIT_COUNT_WIDTH + 1)'(rxCreditReturn &&
          credit_returns_pending != 0));
      if (rxIn_valid || rxOut_valid) begin
        rx_idle_cycles <= '0;
      end else begin
        rx_idle_cycles <= rx_idle_cycles +
          SETTLE_COUNT_WIDTH'(rx_idle_cycles !=
            SETTLE_COUNT_WIDTH'(CREDIT_SETTLE_CYCLES));
      end
    end
  end

  assert_interface_node_tx_pending_until_credit_returned: assert property (
      disable iff (rx_checks_disabled)
      credit_returns_pending_q != 0 |-> txPending
  );

  assert_interface_node_tx_pending_until_all_credits_returned: assert property (
      disable iff (rx_checks_disabled)
      rx_idle_cycles == SETTLE_COUNT_WIDTH'(CREDIT_SETTLE_CYCLES) &&
        !rxOut_valid &&
        rx_credits_available != CREDIT_COUNT_WIDTH'(CREDITS) |-> txPending
  );

  cover_interface_node_tx_pending_until_credit_returned: cover property (
      disable iff (rx_checks_disabled)
      credit_returns_pending_q != 0 && txHold
  );

  // Messages must always make progress and never wait behind register accesses.
  // The spec gives no such rule for a request, which may wait behind messages.
  // So the progress of a request, and the credit it frees, is required only
  // once traffic stops. The credit returns of the Adapter are another
  // condition, so a completion is shown to need none.
  // A request answered as UR is sent on pl_cfg, behind the traffic of the
  // switch. The UR and what is queued behind it are sent once that traffic
  // stops, or once the LTSM has left RESET and SBINIT for good. The URs stop in
  // the same way.
  // A trace meets each of these conditions or does not. A free bit that is
  // stable selects the traces that meet one, and a free flag that rises once
  // marks the start of an idle period. No other property reads them, so with
  // the bits low every other property sees the same traces.
  logic rx_idle_selected, tx_idle_selected, ltsm_up_selected,
    credit_return_selected;
  logic rx_idle_started, tx_idle_started, ltsm_up_started;
  wire rx_idle_active = rx_idle_selected && rx_idle_started;
  wire tx_idle_active = tx_idle_selected && tx_idle_started;
  wire ltsm_up_active = ltsm_up_selected && ltsm_up_started;

  assume_interface_node_trace_selection_stable: assume property (
      $stable({rx_idle_selected, tx_idle_selected, ltsm_up_selected,
        credit_return_selected})
  );

  assume_interface_node_idle_start_held: assume property (
      (rx_idle_started |=> rx_idle_started) and (tx_idle_started |=>
        tx_idle_started) and
      (ltsm_up_started |=> ltsm_up_started)
  );

  assume_interface_node_idle_start_occurs: assume property (
      s_eventually (rx_idle_started && tx_idle_started && ltsm_up_started)
  );

  // lp_cfg and the switch become idle, and the LTSM leaves RESET and SBINIT
  assume_interface_node_rx_idle_after_start: assume property (
      rx_idle_active |-> !rxIn_valid
  );

  assume_interface_node_tx_idle_after_start: assume property (
      tx_idle_active |-> !txIn_valid
  );

  assume_interface_node_ltsm_up_after_start: assume property (
      ltsm_up_active |-> !urRegAccess
  );

  assume_interface_node_adapter_returns_credits: assume property (
      s_eventually (!credit_return_selected ||
        tx_credits_available == CREDIT_COUNT_WIDTH'(CREDITS) || txCreditReturn)
  );

  // Credit of a packet that waits for the link is returned only after the
  // packet is sent
  assert_interface_node_credit_returned: assert property (
      disable iff (rx_checks_disabled)
      rx_idle_selected && (ltsm_up_selected || tx_idle_selected) &&
        rx_credits_available != CREDIT_COUNT_WIDTH'(CREDITS) |->
        s_eventually (rxCreditReturn || rx_blocked_by_frozen_link)
  );

  cover_interface_node_rx_no_credit_available: cover property (
      rx_credits_available == 0
  );

  // No packet is dropped in the node, except where the spec allows it. While
  // the LTSM is in RESET or SBINIT the PHY may discard a register access
  // completion from the Adapter. A request for the remote die may only be
  // answered with a UR completion, so it is never dropped, and neither is a
  // packet for the Adapter.
  // ==========================================================================
  function automatic logic is_discarded(logic [4:0] packet_opcode);
    return is_completion(packet_opcode) && urRegAccess;
  endfunction

  // UR that the remote would have sent. It has 64 bits of data that hold
  // the request header, the tag and byte enables of the request, and Cr set to
  // return the end to end credit that the request used.
  function automatic logic is_ur_for(logic [127:0] completion_packet,
    logic [127:0] request_packet);
    return completion_packet[4:0] == 5'b11001 &&
      completion_packet[26:22] == request_packet[26:22] &&
      completion_packet[21:14] == request_packet[21:14] &&
        completion_packet[34:32] == 3'b001 && completion_packet[61] &&
      completion_packet[127:64] == request_packet[63:0];
  endfunction
  wire rx_parity_is_good = rx_packet[62] == ^rx_packet[61:0] &&
    rx_packet[63] == (has_data(rx_opcode) ? ^rx_packet[127:64] : 1'b0);
  logic rx_discard_seen;
  always_ff @(posedge clk) begin
    if (rst) rx_discard_seen <= 1'b0;
    else if (rx_phase_accepted) begin
      rx_discard_seen <= !rx_last_phase && !rx_framing_error &&
        (rx_discard_seen || is_discarded(rx_opcode));
    end
  end

  // Completions are received only for requests sent. The requester counts a
  // request as outstanding until its completion is delivered or flushed here,
  // and has at most as many as the completion queue holds. So every completion
  // has space.
  logic [6:0] requests_outstanding;
  logic [6:0] completions_pending;
  logic rx_completion_accepted_q;
  wire tx_request_accepted =
    txIn_valid && txIn_ready && is_request(txIn_bits[4:0]);
  wire rx_completion_started =
    rx_first_phase && !rx_has_bad_header_parity &&
      is_completion(rxIn_bits[4:0]);
  wire rx_completion_accepted =
    rx_last_phase && is_completion(rx_opcode) && rx_parity_is_good &&
    !(rx_discard_seen || is_discarded(rx_opcode));
  wire rx_completion_sent =
    rxOut_valid && rxOut_ready && is_completion(rxOut_bits[4:0]);
  always_ff @(posedge clk) begin
    if (rst) begin
      requests_outstanding <= '0;
      completions_pending <= '0;
      rx_completion_accepted_q <= 1'b0;
    end else begin
      // Some requests may never get an answer, so the count stays at its
      // maximum once it is reached
      if (requests_outstanding != '1) begin
        requests_outstanding <=
          requests_outstanding + 7'(tx_request_accepted) -
            7'(rx_completion_started);
      end
      completions_pending <= urRegAccess ? '0 :
        completions_pending + 7'(rx_completion_accepted) -
          7'(rx_completion_sent);
      rx_completion_accepted_q <= rx_completion_accepted;
    end
  end

  assume_interface_node_rx_completion_has_request: assume property (
      rx_completion_started |-> requests_outstanding != 0
  );

  // Completion uses no credit, so one is received only while there is space
  // for it. The channel proves this, as the remote has few requests
  // outstanding.
  assume_interface_node_rx_completion_has_room: assume property (
      rx_completion_started |-> completions_pending < 7'd32
  );

  logic start_tracking_rx;
  logic tracking_rx;
  logic [127:0] tracked_rx_packet;

  // Permission to answer as UR was given while the packet was in the node
  logic tracked_ur_permitted;
  wire tracked_rx_sent = tracking_rx && rxOut_valid && rxOut_ready &&
    rxOut_bits == tracked_rx_packet;
  wire tracked_ur_sent =
    tracking_rx && is_remote_request(tracked_rx_packet) && tx_last_phase &&
    is_ur_for(tx_packet, tracked_rx_packet);
  always_ff @(posedge clk) begin
    if (rst) begin
      tracking_rx <= 1'b0;
      tracked_rx_packet <= '0;
      tracked_ur_permitted <= 1'b0;
    end else if (!tracking_rx) begin
      tracking_rx <= rx_last_phase && start_tracking_rx && rx_parity_is_good &&
        !(rx_discard_seen || is_discarded(rx_opcode));
      tracked_rx_packet <= rx_packet;
      tracked_ur_permitted <= urRegAccess;
    end else if (tracked_rx_sent || tracked_ur_sent ||
      is_discarded(tracked_rx_packet[4:0])) begin
      tracking_rx <= 1'b0;
    end else begin
      tracked_ur_permitted <= tracked_ur_permitted || urRegAccess;
    end
  end

  assume_interface_node_rx_tracking_starts_once: assume property (
      tracking_rx |-> !start_tracking_rx
  );

  // Each of these rules applies again in every clock cycle in which the packet
  // still waits. So a link that stays open from some time on leads to a
  // delivery, and an earlier closed period is no excuse after that.
  assert_interface_node_rx_message_delivered: assert property (
      disable iff (rx_checks_disabled)
      tracking_rx && is_message(tracked_rx_packet[4:0]) |->
        s_eventually (tracked_rx_sent || rx_blocked_by_frozen_link)
  );

  assert_interface_node_rx_packet_delivered: assert property (
      disable iff (rx_checks_disabled)
      rx_idle_selected && (ltsm_up_selected || tx_idle_selected) && tracking_rx &&
        !is_remote_request(tracked_rx_packet) |->
          s_eventually (tracked_rx_sent || is_discarded(tracked_rx_packet[4:0]) ||
            rx_blocked_by_frozen_link)
  );

  // Request for the remote is forwarded or answered as UR. The UR shares
  // pl_cfg with the completions of the switch, which may continue without end.
  assert_interface_node_rx_request_delivered: assert property (
      disable iff (rx_checks_disabled)
      rx_idle_selected && tx_idle_selected && tracking_rx &&
        is_remote_request(tracked_rx_packet) |->
        s_eventually (tracked_rx_sent || tracked_ur_sent ||
          rx_blocked_by_frozen_link)
  );

  cover_interface_node_rx_packet_delivered: cover property (
      disable iff (rx_checks_disabled)
      tracked_rx_sent
  );

  // Packet waits for a closed link, and is sent once the link is open again
  logic tracked_rx_blocked_seen, tracked_rx_link_reopened;
  always_ff @(posedge clk) begin
    if (rst || !tracking_rx) begin
      tracked_rx_blocked_seen <= 1'b0;
      tracked_rx_link_reopened <= 1'b0;
    end else begin
      tracked_rx_blocked_seen <=
        tracked_rx_blocked_seen ||
          rx_blocked_by_frozen_link && rxOut_bits == tracked_rx_packet;
      tracked_rx_link_reopened <= tracked_rx_blocked_seen && is_link_open;
    end
  end

  cover_interface_node_rx_delivered_after_link_reopens: cover property (
      disable iff (rx_checks_disabled)
      tracked_rx_sent && tracked_rx_link_reopened && is_link_open
  );
  logic tracked_rx_follows_bad_header, bad_header_seen_in_burst;
  always_ff @(posedge clk) begin
    if (rst) tracked_rx_follows_bad_header <= 1'b0;
    else if (!tracking_rx) begin
      tracked_rx_follows_bad_header <=
        bad_header_seen_in_burst;
    end
  end

  cover_interface_node_rx_delivered_after_bad_header: cover property (
      disable iff (rx_checks_disabled)
      tracked_rx_sent && tracked_rx_follows_bad_header
  );

  // Adapter keeps the tags of its outstanding requests distinct. A request
  // that timed out, or was lost with the Link, is no longer outstanding. Its
  // tag may be used again while the request is still in the node, and its
  // completion may arrive after that. So nothing is assumed about tags, and the
  // rules hold for any of them. For one free tag, tag_is_unambiguous states
  // that none of this has happened so far. A UR with the tag of the tracked
  // request can then only be the answer to it.
  logic [4:0] tracked_tag;

  assume_interface_node_tracked_tag_stable: assume property (
      $stable(tracked_tag)
  );

  assume_interface_node_tracked_request_has_tracked_tag: assume property (
      start_tracking_rx && rx_last_phase && is_request(rx_opcode) |->
        rx_packet[26:22] == tracked_tag
  );
  wire tag_request_received =
    rx_last_phase && is_request(rx_opcode) && rx_parity_is_good &&
    rx_packet[26:22] == tracked_tag;
  wire tag_completion_sent = tx_last_phase && is_completion(tx_opcode) &&
    tx_packet[26:22] == tracked_tag;
  wire tag_request_forwarded = rxOut_valid && rxOut_ready &&
    is_request(rxOut_bits[4:0]) && rxOut_bits[26:22] == tracked_tag;
  wire tag_completion_received = txIn_valid && txIn_ready &&
    is_completion(txIn_bits[4:0]) && txIn_bits[26:22] == tracked_tag;
  logic [1:0] tag_requests_pending;
  logic [1:0] tag_requests_forwarded;
  always_ff @(posedge clk) begin
    if (rst) begin
      tag_requests_pending <= '0;
      tag_requests_forwarded <= '0;
    end else begin
      tag_requests_pending <=
        tag_requests_pending + 2'(tag_request_received) -
          2'(tag_completion_sent);
      tag_requests_forwarded <=
        tag_requests_forwarded + 2'(tag_request_forwarded) -
          2'(tag_completion_received);
    end
  end
  wire tag_reused = rx_first_phase && is_request(rxIn_bits[4:0]) &&
    5'(128'(rxIn_bits) >> 22) == tracked_tag && tag_requests_pending != 0;
  wire tag_completion_is_late =
    tag_completion_received && tag_requests_forwarded == 0 ||
    tracking_rx && is_remote_request(tracked_rx_packet) && txIn_valid &&
      is_completion(txIn_bits[4:0]) &&
      txIn_bits[26:22] == tracked_rx_packet[26:22];
  logic tag_ambiguity_seen;
  always_ff @(posedge clk) begin
    if (rst) begin
      tag_ambiguity_seen <= 1'b0;
    end else begin
      tag_ambiguity_seen <=
        tag_ambiguity_seen || tag_reused || tag_completion_is_late;
    end
  end
  wire tag_is_unambiguous =
    !tag_ambiguity_seen && !tag_reused && !tag_completion_is_late;

  assert_interface_node_ur_only_when_permitted: assert property (
      disable iff (rx_checks_disabled)
      tag_is_unambiguous && tracked_ur_sent |->
        tracked_ur_permitted || urRegAccess
  );

  cover_interface_node_ur_sent: cover property (tracked_ur_sent);

  // Link went down with a request forwarded and not completed, and its tag
  // is used again by a request that is answered as UR
  logic tag_request_lost;
  always_ff @(posedge clk) begin
    if (rst) tag_request_lost <= 1'b0;
    else if (tag_reused) begin
      tag_request_lost <= tag_requests_forwarded != 0 &&
        urRegAccess;
    end
  end

  cover_interface_node_ur_for_reused_tag: cover property (
      tag_request_lost && tracked_ur_sent &&
        tracked_rx_packet[26:22] == tracked_tag
  );

  // Completion of an abandoned request is received while the next request
  // with the same tag is still in the node, and that request is still forwarded
  logic late_completion_seen;
  always_ff @(posedge clk) begin
    if (rst || !tracking_rx) late_completion_seen <= 1'b0;
    else if (tag_ambiguity_seen && tag_completion_received &&
      is_remote_request(tracked_rx_packet)) begin
      late_completion_seen <= 1'b1;
    end
  end

  cover_interface_node_late_completion_with_tag_in_use: cover property (
      late_completion_seen && tracked_rx_sent
  );

  // Each completion on pl_cfg was received from the switch, or answers a
  // request for the remote that the switch never received. Every completion has
  // an origin, and none is sent twice.
  logic [8:0] tx_completions_pending;
  wire [8:0] tx_completions_added =
    9'(txIn_valid && txIn_ready && is_completion(txIn_bits[4:0])) +
    9'(rx_last_phase && is_remote_request(rx_packet) && rx_parity_is_good);
  wire [8:0] tx_completions_removed =
    9'(rxOut_valid && rxOut_ready && is_remote_request(rxOut_bits)) +
    9'(tx_first_phase && is_completion(txOut_bits[4:0]));
  always_ff @(posedge clk) begin
    if (rst) begin
      tx_completions_pending <= '0;
    end else begin
      tx_completions_pending <=
        tx_completions_pending + tx_completions_added - tx_completions_removed;
    end
  end

  assert_interface_node_tx_completion_has_origin: assert property (
      disable iff (rx_checks_disabled)
      tx_completions_pending + tx_completions_added >= tx_completions_removed
  );

  // Requests for the remote that were never in the node during RESET or SBINIT
  // and may not be answered. The rule uses a count, so it holds for any tags.
  logic [6:0] requests_without_ur_permission;
  wire remote_request_received =
    rx_last_phase && is_remote_request(rx_packet) && rx_parity_is_good;
  wire remote_request_forwarded =
    rxOut_valid && rxOut_ready && is_remote_request(rxOut_bits);
  always_ff @(posedge clk) begin
    if (rst || urRegAccess) begin
      requests_without_ur_permission <= '0;
    end else begin
      requests_without_ur_permission <=
        requests_without_ur_permission -
          7'(remote_request_forwarded && requests_without_ur_permission != 0) +
            7'(remote_request_received);
    end
  end

  assert_interface_node_ur_count_within_permitted: assert property (
      disable iff (rx_checks_disabled)
      tx_first_phase && is_completion(txOut_bits[4:0]) |->
        tx_completions_pending > 9'(requests_without_ur_permission)
  );

  cover_interface_node_ur_count_within_permitted: cover property (
      tx_first_phase && is_completion(txOut_bits[4:0]) &&
        requests_without_ur_permission == 7'd2
  );

  // Packet accepted from the switch is sent on pl_cfg with an unchanged
  // payload, except for the upper 32 bits that a 32 bit payload clears. The
  // Adapter returns its credits, and as on lp_cfg the traffic of the switch
  // ends for the liveness rules.
  // The PHY may withdraw the next message in the queue before its first phase
  // is sent. A pending offer is withdrawn that way when a handshake for another
  // state has replaced it.
  wire tx_message_dropped = txMessageDrop && txMessageNext_valid;
  wire tx_message_accepted =
    txIn_valid && txIn_ready && is_message(txIn_bits[4:0]);
  wire tx_message_started = txPacketCommit_valid &&
    is_message(txPacketCommit_bits[4:0]);
  logic [CREDIT_COUNT_WIDTH-1:0] tx_messages_queued;
  always_ff @(posedge clk) begin
    if (rst) begin
      tx_messages_queued <= '0;
    end else begin
      tx_messages_queued <=
        tx_messages_queued + CREDIT_COUNT_WIDTH'(tx_message_accepted) -
          CREDIT_COUNT_WIDTH'(tx_message_started) -
        CREDIT_COUNT_WIDTH'(tx_message_dropped);
    end
  end

  assert_interface_node_next_message_valid_when_queued: assert property (
      txMessageNext_valid == (tx_messages_queued != 0)
  );

  assert_interface_node_dropped_message_not_sent: assert property (
      tx_message_dropped |-> !tx_message_started
  );

  cover_interface_node_message_dropped: cover property (tx_message_dropped);

  cover_interface_node_message_dropped_from_full_queue: cover property (
      tx_message_dropped && tx_messages_queued == CREDIT_COUNT_WIDTH'(CREDITS)
  );
  logic start_tracking_tx;
  logic tracking_tx;
  logic [127:0] tracked_tx_packet;
  function automatic logic [127:0] expected_tx_packet(
      logic [127:0] packet_bits);
    logic [127:0] expected;
    expected = {packet_bits[127:64], 2'b00, packet_bits[61:0]};
    if (!has_data(packet_bits[4:0])) expected[127:64] = '0;
    if (has_32b_data(packet_bits[4:0])) expected[127:96] = '0;
    return expected;
  endfunction
  wire tracked_tx_sent = tracking_tx && tx_last_phase &&
    expected_tx_packet(tx_packet) == tracked_tx_packet;
  logic [CREDIT_COUNT_WIDTH-1:0] tracked_tx_queue_position;
  logic tracked_tx_started;
  wire tracked_tx_is_queued =
    tracking_tx && is_message(tracked_tx_packet[4:0]) && !tracked_tx_started;
  wire tracked_tx_dropped =
    tx_message_dropped && tracked_tx_is_queued &&
      tracked_tx_queue_position == 0;
  always_ff @(posedge clk) begin
    if (rst) begin
      tracked_tx_queue_position <= '0;
      tracked_tx_started <= 1'b0;
    end else if (!tracking_tx) begin
      tracked_tx_queue_position <=
        tx_messages_queued - CREDIT_COUNT_WIDTH'(tx_message_started) -
          CREDIT_COUNT_WIDTH'(tx_message_dropped);
      tracked_tx_started <= 1'b0;
    end else if (tracked_tx_is_queued &&
      (tx_message_started || tx_message_dropped)) begin
      if (tracked_tx_queue_position == 0) begin
        tracked_tx_started <=
          tx_message_started;
      end else begin
        tracked_tx_queue_position <=
          tracked_tx_queue_position - CREDIT_COUNT_WIDTH'(1);
      end
    end
  end

  assert_interface_node_next_message_is_oldest: assert property (
      tracked_tx_is_queued && tracked_tx_queue_position == 0 |->
        (txMessageNext_bits | PARITY_BITS_MASK[63:0]) ==
          (tracked_tx_packet[63:0] | PARITY_BITS_MASK[63:0])
  );
  always_ff @(posedge clk) begin
    if (rst) begin
      tracking_tx <= 1'b0;
      tracked_tx_packet <= '0;
    end else if (!tracking_tx) begin
      tracking_tx <= txIn_valid && txIn_ready && start_tracking_tx;
      tracked_tx_packet <= expected_tx_packet(txIn_bits);
    end else if (tracked_tx_sent || tracked_tx_dropped) begin
      tracking_tx <= 1'b0;
    end
  end

  assume_interface_node_tx_tracking_starts_once: assume property (
      tracking_tx |-> !start_tracking_tx
  );

  assert_interface_node_tx_message_delivered: assert property (
      credit_return_selected && tracking_tx &&
        is_message(tracked_tx_packet[4:0]) |->
        s_eventually (tracked_tx_sent || tracked_tx_dropped)
  );

  assert_interface_node_tx_completion_delivered: assert property (
      tx_idle_selected && tracking_tx && is_completion(tracked_tx_packet[4:0]) |->
        s_eventually tracked_tx_sent
  );

  // Request waits behind messages, completions and URs
  assert_interface_node_tx_request_delivered: assert property (
      disable iff (rx_checks_disabled)
      tx_idle_selected && credit_return_selected &&
        (ltsm_up_selected || rx_idle_selected) && tracking_tx &&
        is_request(tracked_tx_packet[4:0]) |-> s_eventually tracked_tx_sent
  );

  cover_interface_node_tx_packet_delivered: cover property (tracked_tx_sent);

  assert_interface_node_rx_queues_never_overflow: assert property (
      disable iff (rx_checks_disabled)
      !rxPriorityQueuesFull
  );

  // Wrong CP is reported in the clock cycle after the header, whatever its
  // opcode is and whatever follows it. This also holds if the framing was lost
  // before.
  assert_interface_node_rx_control_parity_error_reported: assert property (
      bad_header_received |=> sbParityErrEvent
  );
  wire bad_data_received =
    rx_last_phase && !header_parity_is_bad && !rx_parity_is_good;

  // Bad packet is not forwarded, so the node itself returns the credit that
  // the packet used. From a time with every credit returned, and as long as no
  // good packet uses one, all credits are returned again soon after the last
  // phase. No credit is returned twice, as never more are returned than were
  // used.
  localparam int CREDITS_RETURNED_CYCLES = CREDITS + 4;
  logic only_bad_packets_pending, bad_packet_used_credit;
  logic [6:0] rx_idle_ungated_cycles;
  always_ff @(posedge clk) begin
    if (rst) begin
      only_bad_packets_pending <= 1'b1;
      bad_packet_used_credit <= 1'b0;
      rx_idle_ungated_cycles <= '0;
    end else begin
      if (rx_last_phase && rx_parity_is_good &&
        !is_completion(rx_opcode)) only_bad_packets_pending <= 1'b0;
      else if (rx_credits_available == CREDIT_COUNT_WIDTH'(CREDITS) &&
        rx_phase == 0 && !rx_credit_used) begin
        only_bad_packets_pending <= 1'b1;
      end
      bad_packet_used_credit <=
        only_bad_packets_pending && (bad_packet_used_credit ||
        (bad_header_received || bad_data_received) &&
          !is_completion(rx_opcode));
      if (rxIn_valid) rx_idle_ungated_cycles <= '0;
      else if (!txHold &&
        rx_idle_ungated_cycles != '1) begin
        rx_idle_ungated_cycles <=
            rx_idle_ungated_cycles + 7'd1;
      end
    end
  end

  assert_interface_node_credits_of_bad_packets_returned: assert property (
      disable iff (rx_checks_disabled)
      only_bad_packets_pending &&
        rx_idle_ungated_cycles >= 7'(CREDITS_RETURNED_CYCLES) |->
          rx_credits_available == CREDIT_COUNT_WIDTH'(CREDITS)
  );

  cover_interface_node_credits_of_bad_packets_returned: cover property (
      disable iff (rx_checks_disabled)
      only_bad_packets_pending && bad_packet_used_credit &&
        rx_idle_ungated_cycles == 7'(CREDITS_RETURNED_CYCLES)
  );

  cover_interface_node_all_credits_used_by_bad_packets: cover property (
      disable iff (rx_checks_disabled)
      only_bad_packets_pending && bad_packet_used_credit &&
        rx_credits_available == 0
  );

  assert_interface_node_rx_data_parity_error_reported: assert property (
      disable iff (rx_checks_disabled)
      bad_data_received |-> ##[0:2] sbParityErrEvent
  );

  assert_interface_node_parity_error_flag_held: assert property (
      sbParityErrEvent |=> sbParityErr
  );
  logic parity_error_report_seen;
  always_ff @(posedge clk) begin
    if (rst) begin
      parity_error_report_seen <= 1'b0;
    end else begin
      parity_error_report_seen <=
        parity_error_report_seen || sbParityErrEvent;
    end
  end

  assert_interface_node_parity_error_flag_has_report: assert property (
      sbParityErr |-> parity_error_report_seen || sbParityErrEvent
  );

  // Each error is reported once and a good packet causes no report, as the flag
  // moves the RDI to LinkError
  logic [1:0] parity_error_reports_pending;
  always_ff @(posedge clk) begin
    if (rst) begin
      parity_error_reports_pending <= '0;
    end else begin
      parity_error_reports_pending <=
        parity_error_reports_pending + 2'(bad_header_received) +
          2'(bad_data_received) -
        2'(sbParityErrEvent);
    end
  end

  assert_interface_node_parity_error_reported_once: assert property (
      disable iff (rx_checks_disabled)
      sbParityErrEvent |->
        parity_error_reports_pending + 2'(bad_data_received) != 0
  );

  // Packets without a gap between them, one with a bad header but the right
  // length, and a good one after it
  always_ff @(posedge clk) begin
    if (rst || !rx_phase_accepted) begin
      bad_header_seen_in_burst <= 1'b0;
    end else begin
      bad_header_seen_in_burst <=
        bad_header_seen_in_burst || bad_header_received;
    end
  end

  cover_interface_node_bad_header_without_data: cover property (
      disable iff (rx_checks_disabled)
      bad_header_received && !rx_framing_error && !has_data(rx_opcode)
  );

  cover_interface_node_bad_header_with_data: cover property (
      disable iff (rx_checks_disabled)
      bad_header_received && !rx_framing_error && has_data(rx_opcode)
  );

  cover_interface_node_bad_header_unsupported_opcode: cover property (
      disable iff (rx_checks_disabled)
      bad_header_received && !is_supported_opcode(rx_opcode)
  );

  cover_interface_node_bad_header_shows_completion: cover property (
      disable iff (rx_checks_disabled)
      bad_header_received && is_completion(rx_opcode)
  );

  cover_interface_node_two_bad_headers_back_to_back: cover property (
      disable iff (rx_checks_disabled)
      bad_header_received && bad_header_seen_in_burst
  );

  cover_interface_node_bad_data_received: cover property (
      disable iff (rx_checks_disabled)
      bad_data_received
  );

  cover_interface_node_framing_restored_after_gap: cover property (
      disable iff (rx_checks_disabled)
      rx_framing_lost && !rxIn_valid ##[1:8] rx_last_phase && rx_parity_is_good
  );

  // Only packets received without error are forwarded, each of them once. Every
  // tracked packet is shown to arrive complete. So a count of the packets
  // pending excludes one without an origin and one sent twice. Requests for the
  // remote and completions on pl_cfg are counted together above.
  // ==========================================================================
  wire rx_packet_accepted = rx_last_phase && rx_parity_is_good;

  // Good packet is presented as soon as it is complete, ahead of the queues,
  // and a bad packet is not. Only a completion may be dropped, while
  // urRegAccess is high.
  assert_interface_node_arrived_packet_matches: assert property (
      disable iff (rx_checks_disabled)
      rx_packet_accepted && !is_completion(rx_opcode) |=>
        rxArrived_valid && rxArrived_bits == $past(rx_packet)
  );

  assert_interface_node_arrived_completion_matches: assert property (
      disable iff (rx_checks_disabled)
      rx_completion_accepted |=> urRegAccess ||
        rxArrived_valid && rxArrived_bits == $past(rx_packet)
  );

  assert_interface_node_arrived_only_for_accepted_packet: assert property (
      disable iff (rx_checks_disabled)
      rxArrived_valid |->
        $past(rx_packet_accepted) && rxArrived_bits == $past(rx_packet)
  );
  wire rx_packet_sent = rxOut_valid && rxOut_ready;
  wire tx_packet_accepted = txIn_valid && txIn_ready;
  wire rx_message_accepted = rx_packet_accepted && is_message(rx_opcode);
  wire rx_message_sent = rx_packet_sent && is_message(rxOut_bits[4:0]);
  wire local_request_accepted =
    rx_packet_accepted && is_request(rx_opcode) &&
      !is_remote_request(rx_packet);
  wire local_request_sent = rx_packet_sent && is_request(rxOut_bits[4:0]) &&
    !is_remote_request(rxOut_bits);
  wire tx_message_received = tx_packet_accepted && is_message(txIn_bits[4:0]);
  wire tx_message_sent = tx_last_phase && is_message(tx_opcode);
  wire tx_request_sent = tx_last_phase && is_request(tx_opcode);
  logic [6:0] rx_messages_pending, local_requests_pending, tx_messages_pending,
    tx_requests_pending;
  logic [6:0] tracked_rx_messages_ahead, tracked_tx_messages_ahead;
  always_ff @(posedge clk) begin
    if (rst) begin
      rx_messages_pending <= '0;
      local_requests_pending <= '0;
      tx_messages_pending <= '0;
      tx_requests_pending <= '0;
      tracked_rx_messages_ahead <= '0;
      tracked_tx_messages_ahead <= '0;
    end else begin
      rx_messages_pending <=
        rx_messages_pending + 7'(rx_message_accepted) - 7'(rx_message_sent);
      local_requests_pending <=
        local_requests_pending + 7'(local_request_accepted) -
          7'(local_request_sent);
      tx_messages_pending <=
        tx_messages_pending + 7'(tx_message_received) - 7'(tx_message_sent) -
          7'(tx_message_dropped);
      tx_requests_pending <=
        tx_requests_pending + 7'(tx_request_accepted) - 7'(tx_request_sent);
      tracked_rx_messages_ahead <=
        (tracking_rx ? tracked_rx_messages_ahead : rx_messages_pending) -
          7'(rx_message_sent);

      // Drop removes a message ahead of the tracked one, or the tracked one
      // itself
      tracked_tx_messages_ahead <=
        (tracking_tx ? tracked_tx_messages_ahead : tx_messages_pending) -
          7'(tx_message_sent) -
        7'(tx_message_dropped && !tracked_tx_dropped &&
          !(tracking_tx && tracked_tx_started));
    end
  end

  assert_interface_node_forwarded_message_was_received: assert property (
      disable iff (rx_checks_disabled)
      rx_message_sent |-> rx_messages_pending != 0
  );

  assert_interface_node_forwarded_local_request_was_received: assert property (
      disable iff (rx_checks_disabled)
      local_request_sent |-> local_requests_pending != 0
  );

  assert_interface_node_rx_completion_has_request: assert property (
      disable iff (rx_checks_disabled)
      rx_completion_sent |-> completions_pending != 0
  );

  // Packet is offered as long as any packet waits, whether the link is open
  // or not. With the rules on the order and on sending each packet once, a
  // closed link loses, duplicates and reorders nothing. Only the reset clears
  // the node. While the remote is unreachable a completion may also be dropped,
  // and a request for the remote is answered in the node.
  logic rx_last_phase_q;
  always_ff @(posedge clk) begin
    rx_last_phase_q <= !rst && rx_last_phase;
  end

  assert_interface_node_rx_out_valid_while_packets_pending: assert property (
      disable iff (rx_checks_disabled)
      !urRegAccess && !rx_last_phase_q &&
        (rx_messages_pending != 0 || local_requests_pending != 0 ||
        completions_pending != 0 || requests_without_ur_permission != 0) |->
          rxOut_valid
  );

  cover_interface_node_all_kinds_wait_for_frozen_link: cover property (
      disable iff (rx_checks_disabled)
      rx_blocked_by_frozen_link && rx_messages_pending != 0 &&
        completions_pending != 0 && requests_without_ur_permission != 0
  );

  // Credit that no waiting packet holds is returned regardless of the link
  // state
  wire [8:0] rx_credits_in_use = 9'(CREDITS) - 9'(rx_credits_available);

  assert_interface_node_unheld_credit_returned: assert property (
      disable iff (rx_checks_disabled)
      rx_phase == 0 && !rx_last_phase_q &&
        rx_credits_in_use > 9'(rx_messages_pending) + 9'(local_requests_pending) +
          tx_completions_pending |->
          s_eventually rxCreditReturn
  );

  cover_interface_node_unheld_credit_while_link_frozen: cover property (
      disable iff (rx_checks_disabled)
      rx_blocked_by_frozen_link && rx_phase == 0 && !rx_last_phase_q &&
        rx_credits_in_use > 9'(rx_messages_pending) + 9'(local_requests_pending) +
          tx_completions_pending
  );

  assert_interface_node_sent_message_was_accepted: assert property (
      tx_message_sent |-> tx_messages_pending != 0
  );

  assert_interface_node_sent_request_was_accepted: assert property (
      tx_request_sent |-> tx_requests_pending != 0
  );

  // Messages keep their order, which the RDI handshakes depend on
  assert_interface_node_rx_messages_in_order: assert property (
      disable iff (rx_checks_disabled)
      tracking_rx && is_message(tracked_rx_packet[4:0]) && rx_message_sent &&
        tracked_rx_messages_ahead == 0 |->
        tracked_rx_sent
  );

  assert_interface_node_tx_messages_in_order: assert property (
      tracking_tx && is_message(tracked_tx_packet[4:0]) && tx_message_sent &&
        tracked_tx_messages_ahead == 0 |->
        tracked_tx_sent
  );

  cover_interface_node_rx_messages_in_order: cover property (
      tracking_rx && is_message(tracked_rx_packet[4:0]) &&
        tracked_rx_messages_ahead == 2 ##1 tracked_rx_sent [->1]
  );

  cover_interface_node_tx_messages_in_order: cover property (
      tracking_tx && is_message(tracked_tx_packet[4:0]) &&
        tracked_tx_messages_ahead == 2
        ##1 tracked_tx_sent [->1]
  );
  logic drop_ahead_seen;
  always_ff @(posedge clk) begin
    if (rst || !tracking_tx) begin
      drop_ahead_seen <= 1'b0;
    end else begin
      drop_ahead_seen <=
        drop_ahead_seen || tx_message_dropped && tracked_tx_is_queued;
    end
  end

  cover_interface_node_tx_sent_after_drop_ahead: cover property (
      tracked_tx_sent && drop_ahead_seen
  );

  // Induction helpers that relate the model to the transmit queues, the
  // serializer and the credit counter of the node
  // ==========================================================================
  function automatic logic is_valid_tx_packet(logic [127:0] packet_bits);
    return is_supported_opcode(packet_bits[4:0]) &&
      (!has_32b_data(packet_bits[4:0]) || packet_bits[127:96] == '0);
  endfunction

  // Every valid entry of a transmit queue is of the class of that queue. URs
  // created in the node share the queue of the completions.
  `define INTERFACE_NODE_TX_QUEUE_CLASS(Q, DEPTH, PREDICATE) \
    for (genvar i = 0; i < DEPTH; i++) begin : g_``Q \
      wire [$clog2(DEPTH)-1:0] entry_offset = \
        $clog2(DEPTH)'(i) - dut.Q.deq_ptr_value; \
      wire [$clog2(DEPTH)-1:0] entry_count = \
        dut.Q.enq_ptr_value - dut.Q.deq_ptr_value; \
      wire is_queue_full = dut.Q.maybe_full && entry_count == 0; \
      assert_interface_node_inv_tx_queue_holds_its_class: assert property ( \
        (is_queue_full || entry_offset < entry_count) |-> \
          PREDICATE(dut.Q.ram_ext.Memory[i][4:0])); \
    end
  `INTERFACE_NODE_TX_QUEUE_CLASS(txQueues_0, CREDITS, is_message)
  `INTERFACE_NODE_TX_QUEUE_CLASS(txQueues_1, 32, is_completion)
  `INTERFACE_NODE_TX_QUEUE_CLASS(txQueues_2, CREDITS, is_request)
  `undef INTERFACE_NODE_TX_QUEUE_CLASS

  // No supported opcode belongs to the other class, so its queue stays empty
  assert_interface_node_inv_tx_other_queue_empty: assert property (
      dut.txQueues_3.enq_ptr_value == dut.txQueues_3.deq_ptr_value &&
        !dut.txQueues_3.maybe_full
  );

  // Serializer holds the rest of the packet being sent. Together with the
  // phases already sent this is a complete packet with its parity set.
  wire [127:0] serializer_packet =
    tx_partial_packet | dut.serializer.dataReg << (tx_phase * NC);

  assert_interface_node_inv_serializer_idle: assert property (
      !dut.serializer.inProgress |-> tx_phase == 0 && tx_partial_packet == '0
  );

  assert_interface_node_inv_serializer_holds_packet: assert property (
      dut.serializer.inProgress |->
        3'(dut.serializer.beatCounter) == tx_phase &&
        3'(dut.serializer.lastBeat) ==
          3'(packet_phases(serializer_packet[4:0]) - 1) &&
        (tx_phase == 0 || tx_opcode_q == serializer_packet[4:0]) &&
          is_valid_tx_packet(serializer_packet) &&
        serializer_packet[62] == ^serializer_packet[61:0] &&
        serializer_packet[63] ==
          (has_data(serializer_packet[4:0]) ? ^serializer_packet[127:64] : 1'b0)
  );

  // Serializer holds the packet that the node committed, except for CP and
  // DP
  assert_interface_node_inv_serializer_holds_committed_packet: assert property (
      dut.serializer.inProgress |->
        (serializer_packet | PARITY_BITS_MASK) ==
          (committed_packet_q | PARITY_BITS_MASK) &&
        txPacketLeft_bits == committed_packet_q[63:0]
  );

  // Node uses a credit when the serializer is loaded, one cycle before the
  // first phase is sent
  assert_interface_node_inv_tx_credit_count: assert property (
      tx_credits_available == CREDIT_COUNT_WIDTH'(dut.txCreditCounter) +
        CREDIT_COUNT_WIDTH'(tx_credit_used)
  );

  // Every valid entry of a receive queue is of the class of that queue. The
  // queue of the other class, which no supported opcode belongs to, has none.
  `define INTERFACE_NODE_RX_QUEUE_CLASS(Q, DEPTH, PREDICATE) \
    for (genvar i = 0; i < DEPTH; i++) begin : g_rx_``Q \
      wire [$clog2(DEPTH)-1:0] entry_offset = \
        $clog2(DEPTH)'(i) - dut.priorityQueue.Q.deq_ptr_value; \
      wire [$clog2(DEPTH)-1:0] entry_count = \
        dut.priorityQueue.Q.enq_ptr_value - \
        dut.priorityQueue.Q.deq_ptr_value; \
      wire is_queue_full = dut.priorityQueue.Q.maybe_full && entry_count == 0; \
      assert_interface_node_inv_rx_queue_holds_its_class: assert property ( \
        disable iff (rx_checks_disabled) \
        (is_queue_full || entry_offset < entry_count) |-> \
          PREDICATE(dut.priorityQueue.Q.ram_ext.Memory[i][4:0])); \
    end
  `INTERFACE_NODE_RX_QUEUE_CLASS(queues_0, CREDITS, is_message)
  `INTERFACE_NODE_RX_QUEUE_CLASS(queues_1, 32, is_completion)
  `INTERFACE_NODE_RX_QUEUE_CLASS(queues_2, CREDITS, is_request)
  `undef INTERFACE_NODE_RX_QUEUE_CLASS
  assert_interface_node_inv_rx_other_queue_empty: assert property (
      disable iff (rx_checks_disabled)
      dut.priorityQueue.queues_3.enq_ptr_value ==
        dut.priorityQueue.queues_3.deq_ptr_value &&
        !dut.priorityQueue.queues_3.maybe_full
  );

  // Deserializer counts the same phases as the model, and does so again
  // after the gap that ends lost framing
  wire deserializer_output_valid = dut.deserializer.inProgress &&
    dut.deserializer.beatCounter == 0;

  // Deserializer holds the phases received so far, and the complete packet
  // as it leaves. Like the model, it marks a packet that a flush applied to.
  logic [127:0] rx_packet_q;
  always_ff @(posedge clk) begin
    if (rst) rx_packet_q <= '0;
    else if (rx_last_phase) rx_packet_q <= rx_packet;
  end
  wire [127:0] deserializer_packet = {dut.deserializer.dataReg_3,
    dut.deserializer.dataReg_2, dut.deserializer.dataReg_1,
    dut.deserializer.dataReg_0};
  wire [127:0] received_bits_mask = (128'(1) << (rx_phase * NC)) - 1'b1;

  // Any register access flush of the packet's class marks the packet
  logic rx_flush_seen;
  always_ff @(posedge clk) begin
    if (rst) rx_flush_seen <= 1'b0;
    else if (rx_phase_accepted) begin
      rx_flush_seen <= !rx_last_phase && !rx_framing_error && (rx_flush_seen ||
        is_request(rx_opcode) && flushCompleterRegAccess ||
        is_completion(rx_opcode) && (flushRequesterRegAccess || urRegAccess));
    end
  end

  assert_interface_node_inv_flush_only_for_completion: assert property (
      rx_flush_seen == rx_discard_seen &&
        (!rx_flush_seen || rx_phase != 0 && is_completion(rx_opcode_q))
  );

  assert_interface_node_inv_deserializer_bits: assert property (
      rx_framing_lost ||
        (deserializer_packet & received_bits_mask) == rx_partial_packet
  );

  assert_interface_node_inv_deserializer_packet: assert property (
      disable iff (rx_checks_disabled)
      (!deserializer_output_valid || deserializer_packet == rx_packet_q) &&
        (rx_phase == 0 || dut.deserializer.invalidatePacket == rx_flush_seen) &&
        (!rx_completion_accepted_q || !dut.deserializer.invalidatePacket &&
           rx_packet_q[62] == ^rx_packet_q[61:0] &&
           rx_packet_q[63] == (has_data(rx_packet_q[4:0]) ?
                                 ^rx_packet_q[127:64] : 1'b0))
  );

  assert_interface_node_inv_deserializer_phase: assert property (
      rx_framing_lost || 3'(dut.deserializer.beatCounter) == rx_phase &&
        (rx_phase == 0 || dut.deserializer.inProgress &&
           (!is_supported_opcode(rx_opcode_q) ||
             3'(dut.deserializer.lastBeat) ==
               3'(packet_phases(rx_opcode_q) - 1)) &&
           dut.deserializer.dataReg_0[4:0] == rx_opcode_q) &&
        (!deserializer_output_valid ||
          dut.deserializer.dataReg_0[4:0] == rx_opcode_q)
  );

  // Only a header with a wrong CP has an unsupported opcode. After the header
  // its flag matches the bits received, and its length was right.
  assert_interface_node_inv_bad_parity_flag: assert property (
      rx_phase != 0 |->
        (header_parity_is_bad_q || is_supported_opcode(rx_opcode_q)) &&
          rx_partial_packet[4:0] == rx_opcode_q &&
          (32'(rx_phase) < HEADER_PHASES ||
           header_parity_is_bad_q ==
             (rx_partial_packet[62] != ^rx_partial_packet[61:0]) &&
             is_supported_opcode(rx_opcode_q) && has_data(rx_opcode_q) &&
               (!header_parity_is_bad_q || intended_with_data_q))
  );

  // Every credit that the Adapter used is still in the node. It is in the
  // deserializer, in a queue whose packets use credits, or pending return.
  `define INTERFACE_NODE_RX_QUEUE_COUNT(Q, DEPTH) \
    (dut.priorityQueue.Q.maybe_full && \
     dut.priorityQueue.Q.enq_ptr_value == dut.priorityQueue.Q.deq_ptr_value \
       ? 7'(DEPTH) : 7'($clog2(DEPTH)'(dut.priorityQueue.Q.enq_ptr_value - \
                              dut.priorityQueue.Q.deq_ptr_value)))

  // Header with a wrong CP returns its credit at once, ahead of the data
  logic bad_header_received_q, early_credit_return_seen;
  always_ff @(posedge clk) begin
    if (rst) begin
      bad_header_received_q <= 1'b0;
      early_credit_return_seen <= 1'b0;
    end else begin
      bad_header_received_q <= bad_header_received;
      early_credit_return_seen <=
        bad_header_received_q && has_data(rx_opcode_q) ||
          early_credit_return_seen && rx_phase != 0;
    end
  end

  // Node checks the CP in the clock cycle after the last phase of the
  // header, and holds a wrong result until the end of the packet
  logic rx_last_header_phase_q;
  always_ff @(posedge clk) begin
    rx_last_header_phase_q <=
      !rst && rx_last_header_phase;
  end

  assert_interface_node_inv_deserializer_header_check: assert property (
      disable iff (rx_checks_disabled)
      dut.deserializer.headerIn == rx_last_header_phase_q &&
        (rx_phase == 0 && !deserializer_output_valid ||
         dut.deserializer.headerBad == early_credit_return_seen) &&
        (!bad_header_received_q ||
          deserializer_packet[62] != ^deserializer_packet[61:0])
  );

  // Relations between the flags of the model. The credit is returned before the
  // data is received, an accepted completion had a good CP, and the first clock
  // cycle with lost framing is the one after the header.
  assert_interface_node_inv_early_credit_return: assert property (
      bad_header_received_q ==
        (rx_last_header_phase_q && header_parity_is_bad_q) &&
      (!bad_header_received_q || rx_phase != 0 || rx_framing_lost ||
        !has_data(rx_opcode_q)) &&
      (!rx_last_header_phase_q || 32'(rx_phase) == HEADER_PHASES ||
        rx_phase == 0) &&
      (32'(rx_phase) != HEADER_PHASES || rx_last_header_phase_q) &&
      (32'(rx_phase) <= HEADER_PHASES ||
        early_credit_return_seen == header_parity_is_bad_q) &&
      (!early_credit_return_seen ||
        header_parity_is_bad_q && has_data(rx_opcode_q) &&
         (32'(rx_phase) > HEADER_PHASES || rx_phase == 0)) &&
      (!rx_completion_accepted_q ||
        !header_parity_is_bad_q && rx_phase == 0 && !bad_header_received_q &&
          !early_credit_return_seen) &&
      (!rx_framing_lost ||
        rx_phase == 0 && header_parity_is_bad_q &&
          (rx_state_unknown_q || bad_header_received_q))
  );
  wire [6:0] credits_held_by_node = 7'((bad_header_received_q ||
      (rx_phase != 0 || deserializer_output_valid) &&
        !early_credit_return_seen) && !is_completion(rx_opcode_q)) +
    `INTERFACE_NODE_RX_QUEUE_COUNT(queues_0, CREDITS) +
      `INTERFACE_NODE_RX_QUEUE_COUNT(queues_2, CREDITS) +
    `INTERFACE_NODE_RX_QUEUE_COUNT(queues_3, CREDITS) +
      7'(dut.rxCreditsPending);

  assert_interface_node_inv_rx_credit_count: assert property (
      disable iff (rx_checks_disabled)
      7'(rx_credits_available) + credits_held_by_node == 7'(CREDITS)
  );

  assert_interface_node_inv_credit_counts_equal: assert property (
      bad_parity_seen_q ||
        !rx_state_unknown_q && !rx_framing_lost && !header_parity_is_bad_q &&
        rx_credits_available == adapter_credits_available &&
          rx_credits_available <= CREDIT_COUNT_WIDTH'(CREDITS)
  );

  // These rules are for the credits that txPending has to wait for. The node
  // counts each pending return. With no packet arriving, only a request that is
  // answered in the node is still queued, behind an answer that has to be sent
  // first. A completion may also be queued for the one cycle that drops it when
  // the remote becomes unreachable.
  assert_interface_node_inv_credit_returns_counted: assert property (
      disable iff (rx_checks_disabled)
      credit_returns_pending_q <= CREDIT_COUNT_WIDTH'(dut.rxCreditsPending)
  );

  assert_interface_node_inv_rx_idle_cycles: assert property (
      disable iff (rx_checks_disabled)
      (rx_idle_cycles < SETTLE_COUNT_WIDTH'(1) || rx_phase == 0) &&
      (rx_idle_cycles < SETTLE_COUNT_WIDTH'(2) ||
        !deserializer_output_valid && !bad_header_received_q &&
        (rxOut_valid || `INTERFACE_NODE_RX_QUEUE_COUNT(queues_0, CREDITS) == 0 &&
          (`INTERFACE_NODE_RX_QUEUE_COUNT(queues_1, 32) == 0 ||
            urRegAccess && rx_idle_cycles == SETTLE_COUNT_WIDTH'(2)))) &&
      (rx_idle_cycles < SETTLE_COUNT_WIDTH'(4) || txPending || rxOut_valid ||
        7'(rx_credits_available) == 7'(CREDITS))
  );

  assert_interface_node_inv_loose: assert property (
      disable iff (rx_checks_disabled)
      rx_phase == 0 && !rx_last_phase_q &&
        rx_credits_in_use > 9'(rx_messages_pending) + 9'(local_requests_pending) +
          tx_completions_pending |->
          dut.rxCreditsPending != '0 || bad_header_received_q
  );

  assert_interface_node_inv_pending_credit_returned_at_once: assert property (
      disable iff (rx_checks_disabled)
      dut.rxCreditsPending != '0 && !txHold |-> rxCreditReturn
  );

  // Packet leaves the deserializer in the clock cycle after its last phase.
  // While only bad packets use credits nothing is queued, and one pending
  // credit is returned per clock cycle.
  assert_interface_node_inv_only_bad_packets: assert property (
      disable iff (rx_checks_disabled)
      (rx_idle_ungated_cycles == '0 ||
        !deserializer_output_valid && !bad_header_received_q) &&
        (!only_bad_packets_pending ||
          `INTERFACE_NODE_RX_QUEUE_COUNT(queues_0, CREDITS) == 0 &&
           `INTERFACE_NODE_RX_QUEUE_COUNT(queues_2, CREDITS) == 0 &&
           (!deserializer_output_valid || is_completion(rx_opcode_q) ||
             bad_header_received_q || early_credit_return_seen ||
            rx_packet_q[63] != (has_data(rx_packet_q[4:0]) ?
                                  ^rx_packet_q[127:64] : 1'b0)) &&
           (rx_idle_ungated_cycles < 7'd3 || dut.rxCreditsPending == '0 ||
            7'(dut.rxCreditsPending) + rx_idle_ungated_cycles <=
              7'(CREDITS + 3)))
  );

  assert_interface_node_inv_rx_request_count: assert property (
      disable iff (rx_checks_disabled)
      7'(dut.queuedRegRequestCount) ==
        `INTERFACE_NODE_RX_QUEUE_COUNT(queues_2, CREDITS)
  );

  // Completion that the model just accepted is the one leaving the
  // deserializer, and no completion is queued that the model did not accept
  assert_interface_node_inv_accepted_completion_leaves: assert property (
      disable iff (rx_checks_disabled)
      (!rx_completion_accepted_q ||
        deserializer_output_valid && is_completion(rx_opcode_q)) &&
        (!(dut.gatedDeserializerValid && is_completion(rx_opcode_q)) ||
          rx_completion_accepted_q)
  );

  // Pending completions are queued, or one is leaving the deserializer, and
  // there is space for the one being received
  assert_interface_node_inv_completion_count: assert property (
      disable iff (rx_checks_disabled)
      completions_pending == `INTERFACE_NODE_RX_QUEUE_COUNT(queues_1, 32) +
        7'(rx_completion_accepted_q) &&
        completions_pending +
          7'(rx_phase != 0 && !header_parity_is_bad_q &&
            is_completion(rx_opcode_q)) <= 7'd32
  );

  // Completion pending for pl_cfg is queued for it, or is still a request for
  // the remote that leaves the deserializer or is queued for the switch
  logic [6:0] remote_requests_queued;
  always_comb begin
    remote_requests_queued = '0;
    for (int i = 0; i < CREDITS; i++) begin
      automatic logic [$clog2(CREDITS)-1:0] entry_offset =
        $clog2(CREDITS)'(i) - dut.priorityQueue.queues_2.deq_ptr_value;
      automatic logic [$clog2(CREDITS)-1:0] entry_count =
        dut.priorityQueue.queues_2.enq_ptr_value -
        dut.priorityQueue.queues_2.deq_ptr_value;
      automatic logic is_queue_full =
        dut.priorityQueue.queues_2.maybe_full && entry_count == 0;
      if ((is_queue_full || entry_offset < entry_count) &&
          dut.priorityQueue.queues_2.ram_ext.Memory[i][58]) begin
        remote_requests_queued = remote_requests_queued + 7'd1;
      end
    end
  end
  wire deserializer_has_remote_request =
    deserializer_output_valid && is_remote_request(rx_packet_q) &&
    rx_packet_q[62] == ^rx_packet_q[61:0] &&
    rx_packet_q[63] == (has_data(rx_packet_q[4:0]) ?
                          ^rx_packet_q[127:64] : 1'b0);
  wire [6:0] tx_completions_queued =
    dut.txQueues_1.maybe_full &&
      dut.txQueues_1.enq_ptr_value == dut.txQueues_1.deq_ptr_value ? 7'd32 :
      7'(5'(dut.txQueues_1.enq_ptr_value - dut.txQueues_1.deq_ptr_value));

  // Completion loaded into the serializer counts as pending until its first
  // phase
  wire serializer_has_unsent_completion =
    dut.serializer.inProgress && tx_phase == 0 &&
    is_completion(dut.serializer.dataReg[4:0]);

  assert_interface_node_inv_tx_completion_count: assert property (
      disable iff (rx_checks_disabled)
      tx_completions_pending == 9'(tx_completions_queued) +
        9'(remote_requests_queued) + 9'(deserializer_has_remote_request) +
        9'(serializer_has_unsent_completion)
  );

  // Each request pending with the free tag is in the node, was forwarded, or is
  // answered by a completion that is not sent on pl_cfg yet
  logic [6:0] tag_requests_queued;
  logic tag_requests_match_tracked;
  always_comb begin
    tag_requests_queued = '0;
    tag_requests_match_tracked = 1'b1;
    for (int i = 0; i < CREDITS; i++) begin
      automatic logic [$clog2(CREDITS)-1:0] entry_offset =
        $clog2(CREDITS)'(i) - dut.priorityQueue.queues_2.deq_ptr_value;
      automatic logic [$clog2(CREDITS)-1:0] entry_count =
        dut.priorityQueue.queues_2.enq_ptr_value -
        dut.priorityQueue.queues_2.deq_ptr_value;
      automatic logic is_queue_full =
        dut.priorityQueue.queues_2.maybe_full && entry_count == 0;
      if ((is_queue_full || entry_offset < entry_count) &&
          dut.priorityQueue.queues_2.ram_ext.Memory[i][26:22] == tracked_tag)
      begin
        tag_requests_queued = tag_requests_queued + 7'd1;
        tag_requests_match_tracked = tag_requests_match_tracked &&
          dut.priorityQueue.queues_2.ram_ext.Memory[i] == tracked_rx_packet;
      end
    end
  end
  logic [6:0] tag_completions_queued;
  always_comb begin
    tag_completions_queued = '0;
    for (int i = 0; i < 32; i++) begin
      automatic logic [4:0] entry_offset = 5'(i) - dut.txQueues_1.deq_ptr_value;
      automatic logic [4:0] entry_count =
        dut.txQueues_1.enq_ptr_value - dut.txQueues_1.deq_ptr_value;
      automatic logic is_queue_full =
        dut.txQueues_1.maybe_full && entry_count == 0;
      if ((is_queue_full || entry_offset < entry_count) &&
          dut.txQueues_1.ram_ext.Memory[i][26:22] == tracked_tag) begin
        tag_completions_queued = tag_completions_queued + 7'd1;
      end
    end
  end
  wire deserializer_has_tag_request =
    deserializer_output_valid && is_request(rx_packet_q[4:0]) &&
    rx_packet_q[26:22] == tracked_tag &&
    rx_packet_q[62] == ^rx_packet_q[61:0] &&
    rx_packet_q[63] == (has_data(rx_packet_q[4:0]) ?
                          ^rx_packet_q[127:64] : 1'b0);
  wire serializer_has_tag_completion =
    dut.serializer.inProgress && is_completion(serializer_packet[4:0]) &&
    serializer_packet[26:22] == tracked_tag;
  wire [6:0] tag_requests_in_rx =
    tag_requests_queued + 7'(deserializer_has_tag_request);

  // While the tag is unambiguous, at most one request is pending with it, and
  // none while another one with the same tag is received. This is one rule, as
  // neither the count nor the balance is inductive without the other.
  assert_interface_node_inv_tracked_tag_count: assert property (
      disable iff (rx_checks_disabled)
      !tag_ambiguity_seen |-> tag_requests_pending <= 2'd1 &&
        (tag_requests_pending == 0 || rx_phase == 0 || !is_request(rx_opcode_q) ||
         rx_partial_packet[26:22] != tracked_tag) &&
        7'(tag_requests_pending) == tag_requests_in_rx +
          7'(tag_requests_forwarded) + tag_completions_queued +
            7'(serializer_has_tag_completion)
  );

  assert_interface_node_inv_unpermitted_requests_held: assert property (
      disable iff (rx_checks_disabled)
      requests_without_ur_permission <=
        remote_requests_queued + 7'(deserializer_has_remote_request)
  );

  // Tracked request is the only one pending with its tag until it may be
  // answered, so no completion with its tag is pending for pl_cfg
  assert_interface_node_inv_tracked_tag_is_unique: assert property (
      disable iff (rx_checks_disabled)
      !tag_ambiguity_seen && tracking_rx && is_request(tracked_rx_packet[4:0]) &&
        !tracked_ur_permitted |->
        tag_requests_pending == 2'd1 && tag_requests_in_rx == 7'd1 &&
          tag_requests_match_tracked &&
          (!deserializer_has_tag_request || rx_packet_q == tracked_rx_packet)
  );

  // Position of a packet in a queue, from its slot and the pointers of the
  // queue
  `define INTERFACE_NODE_SLOT_IS_VALID(Q, WIDTH, SLOT) \
    ((Q.maybe_full && Q.enq_ptr_value == Q.deq_ptr_value) || \
     WIDTH'(WIDTH'(SLOT) - Q.deq_ptr_value) < \
     WIDTH'(Q.enq_ptr_value - Q.deq_ptr_value))
  localparam int CREDIT_INDEX_WIDTH = $clog2(CREDITS);

  // Tracked packet from lp_cfg leaves the deserializer in the cycle after
  // its last phase, is queued by class, and then waits in a known slot. A
  // request answered as UR then waits as that UR in the completion queue and
  // the serializer until its last phase.
  logic [4:0] tracked_rx_slot;
  logic tracked_rx_queued;
  logic tracked_ur_created;
  logic [4:0] tracked_ur_slot;
  logic tracked_ur_in_serializer;
  wire rx_message_enqueued = dut.priorityQueue.queues_0.io_enq_valid &&
    dut.priorityQueue.queues_0.io_enq_ready;
  wire rx_completion_enqueued = dut.priorityQueue.queues_1.io_enq_valid &&
    dut.priorityQueue.queues_1.io_enq_ready;
  wire rx_request_enqueued = dut.priorityQueue.queues_2.io_enq_valid &&
    dut.priorityQueue.queues_2.io_enq_ready;
  wire [4:0] rx_enqueue_slot =
    is_message(tracked_rx_packet[4:0]) ?
      5'(dut.priorityQueue.queues_0.enq_ptr_value) :
    is_completion(tracked_rx_packet[4:0]) ?
      5'(dut.priorityQueue.queues_1.enq_ptr_value) :
                           5'(dut.priorityQueue.queues_2.enq_ptr_value);
  wire tracked_ur_accepted =
    tracked_rx_queued && !tracked_ur_created && dut.urEnq_valid &&
    dut.urEnq_ready &&
    dut.priorityQueue.queues_2.deq_ptr_value ==
      CREDIT_INDEX_WIDTH'(tracked_rx_slot);
  always_ff @(posedge clk) begin
    if (rst || !tracking_rx) begin
      tracked_rx_queued <= 1'b0;
      tracked_rx_slot <= '0;
      tracked_ur_created <= 1'b0;
      tracked_ur_slot <= '0;
      tracked_ur_in_serializer <= 1'b0;
    end else if (!tracked_rx_queued) begin
      tracked_rx_queued <= 1'b1;
      tracked_rx_slot <= rx_enqueue_slot;
    end else if (tracked_ur_accepted) begin
      tracked_ur_created <= 1'b1;
      tracked_ur_slot <= dut.txQueues_1.enq_ptr_value;
    end else if (tracked_ur_created && dut.txQueues_1.io_deq_valid &&
                 dut.txQueues_1.io_deq_ready &&
                 dut.txQueues_1.deq_ptr_value == tracked_ur_slot) begin
      tracked_ur_in_serializer <= 1'b1;
    end
  end
  wire tracked_rx_is_in_queue =
    is_message(tracked_rx_packet[4:0]) ?
      `INTERFACE_NODE_SLOT_IS_VALID(dut.priorityQueue.queues_0,
        CREDIT_INDEX_WIDTH, tracked_rx_slot) &&
      dut.priorityQueue.queues_0.ram_ext.Memory[
        CREDIT_INDEX_WIDTH'(tracked_rx_slot)] == tracked_rx_packet :
    is_completion(tracked_rx_packet[4:0]) ?
      `INTERFACE_NODE_SLOT_IS_VALID(dut.priorityQueue.queues_1, 5,
        tracked_rx_slot) &&
      dut.priorityQueue.queues_1.ram_ext.Memory[tracked_rx_slot] ==
        tracked_rx_packet :
      `INTERFACE_NODE_SLOT_IS_VALID(dut.priorityQueue.queues_2,
        CREDIT_INDEX_WIDTH, tracked_rx_slot) &&
      dut.priorityQueue.queues_2.ram_ext.Memory[
        CREDIT_INDEX_WIDTH'(tracked_rx_slot)] == tracked_rx_packet;
  wire tracked_rx_enqueued =
    is_message(tracked_rx_packet[4:0]) ? rx_message_enqueued :
    is_completion(tracked_rx_packet[4:0]) ? rx_completion_enqueued ||
      urRegAccess : rx_request_enqueued;
  wire tracked_ur_is_pending = tracked_ur_in_serializer ?
    dut.serializer.inProgress &&
      is_ur_for(serializer_packet, tracked_rx_packet) :
    `INTERFACE_NODE_SLOT_IS_VALID(dut.txQueues_1, 5, tracked_ur_slot) &&
    is_ur_for(dut.txQueues_1.ram_ext.Memory[tracked_ur_slot],
      tracked_rx_packet);

  assert_interface_node_inv_tracked_steps_in_order: assert property (
      (!tracked_ur_created || tracked_rx_queued) &&
        (!tracked_ur_in_serializer || tracked_ur_created)
  );

  assert_interface_node_inv_tracked_rx_location: assert property (
      disable iff (rx_checks_disabled)
      tracking_rx |->
        (!tracked_rx_queued ?
          deserializer_output_valid && rx_packet_q == tracked_rx_packet &&
            tracked_rx_enqueued :
         tracked_ur_created ?
           is_remote_request(tracked_rx_packet) && tracked_ur_is_pending :
             tracked_rx_is_in_queue)
  );

  // Tracked packet is in its queue one cycle after it was received. A
  // message there is offered to the switch at once, as nothing else has
  // priority over it.
  assert_interface_node_inv_tracked_rx_queued_next_cycle: assert property (
      disable iff (rx_checks_disabled)
      tracking_rx && !tracked_rx_queued |=> tracked_rx_queued
  );

  assert_interface_node_inv_message_offered_while_queued: assert property (
      disable iff (rx_checks_disabled)
      tracking_rx && is_message(tracked_rx_packet[4:0]) && tracked_rx_queued |->
        rxOut_valid && is_message(rxOut_bits[4:0])
  );

  // Tracked packet from the switch waits in a known slot of the transmit
  // queue of its class, then in the serializer until its last phase
  logic [4:0] tracked_tx_slot;
  logic tracked_tx_in_serializer;
  wire [4:0] tx_enqueue_slot =
    is_message(txIn_bits[4:0]) ? 5'(dut.txQueues_0.enq_ptr_value) :
    is_completion(txIn_bits[4:0]) ? 5'(dut.txQueues_1.enq_ptr_value) :
                             5'(dut.txQueues_2.enq_ptr_value);
  wire tracked_tx_dequeued =
    is_message(tracked_tx_packet[4:0]) ?
      dut.txQueues_0.io_deq_valid && dut.txQueues_0.io_deq_ready &&
      dut.txQueues_0.deq_ptr_value == CREDIT_INDEX_WIDTH'(tracked_tx_slot) :
    is_completion(tracked_tx_packet[4:0]) ?
      dut.txQueues_1.io_deq_valid && dut.txQueues_1.io_deq_ready &&
      dut.txQueues_1.deq_ptr_value == tracked_tx_slot :
      dut.txQueues_2.io_deq_valid && dut.txQueues_2.io_deq_ready &&
      dut.txQueues_2.deq_ptr_value == CREDIT_INDEX_WIDTH'(tracked_tx_slot);
  always_ff @(posedge clk) begin
    if (rst || !tracking_tx) begin
      tracked_tx_in_serializer <= 1'b0;
      tracked_tx_slot <= tx_enqueue_slot;
    end else if (tracked_tx_dequeued) begin
      tracked_tx_in_serializer <= 1'b1;
    end
  end
  wire tracked_tx_is_in_queue =
    is_message(tracked_tx_packet[4:0]) ?
      `INTERFACE_NODE_SLOT_IS_VALID(dut.txQueues_0, CREDIT_INDEX_WIDTH,
        tracked_tx_slot) &&
      expected_tx_packet(dut.txQueues_0.ram_ext.Memory[
        CREDIT_INDEX_WIDTH'(tracked_tx_slot)]) == tracked_tx_packet :
    is_completion(tracked_tx_packet[4:0]) ?
      `INTERFACE_NODE_SLOT_IS_VALID(dut.txQueues_1, 5, tracked_tx_slot) &&
      expected_tx_packet(dut.txQueues_1.ram_ext.Memory[tracked_tx_slot]) ==
        tracked_tx_packet :
      `INTERFACE_NODE_SLOT_IS_VALID(dut.txQueues_2, CREDIT_INDEX_WIDTH,
        tracked_tx_slot) &&
      expected_tx_packet(dut.txQueues_2.ram_ext.Memory[
        CREDIT_INDEX_WIDTH'(tracked_tx_slot)]) == tracked_tx_packet;

  assert_interface_node_inv_tracked_tx_location: assert property (
      tracking_tx |->
        (tracked_tx_in_serializer ?
          dut.serializer.inProgress &&
            expected_tx_packet(serializer_packet) == tracked_tx_packet :
          tracked_tx_is_in_queue)
  );
  `undef INTERFACE_NODE_SLOT_IS_VALID

  `define INTERFACE_NODE_TX_QUEUE_COUNT(Q, DEPTH) \
    (dut.Q.maybe_full && dut.Q.enq_ptr_value == dut.Q.deq_ptr_value ? \
       7'(DEPTH) : 7'($clog2(DEPTH)'(dut.Q.enq_ptr_value - dut.Q.deq_ptr_value)))
  wire deserializer_has_good_packet =
    deserializer_output_valid && rx_packet_q[62] == ^rx_packet_q[61:0] &&
    rx_packet_q[63] == (has_data(rx_packet_q[4:0]) ?
                          ^rx_packet_q[127:64] : 1'b0);
  logic [6:0] local_requests_queued;
  always_comb begin
    local_requests_queued = '0;
    for (int i = 0; i < CREDITS; i++) begin
      automatic logic [CREDIT_INDEX_WIDTH-1:0] entry_offset =
        CREDIT_INDEX_WIDTH'(i) - dut.priorityQueue.queues_2.deq_ptr_value;
      automatic logic [CREDIT_INDEX_WIDTH-1:0] entry_count =
        dut.priorityQueue.queues_2.enq_ptr_value -
        dut.priorityQueue.queues_2.deq_ptr_value;
      automatic logic is_queue_full =
        dut.priorityQueue.queues_2.maybe_full && entry_count == 0;
      if ((is_queue_full || entry_offset < entry_count) &&
          !dut.priorityQueue.queues_2.ram_ext.Memory[i][58]) begin
        local_requests_queued = local_requests_queued + 7'd1;
      end
    end
  end

  assert_interface_node_inv_rx_message_count: assert property (
      disable iff (rx_checks_disabled)
      rx_messages_pending == `INTERFACE_NODE_RX_QUEUE_COUNT(queues_0, CREDITS) +
        7'(deserializer_has_good_packet && is_message(rx_packet_q[4:0]))
  );

  assert_interface_node_inv_local_request_count: assert property (
      disable iff (rx_checks_disabled)
      local_requests_pending == local_requests_queued +
        7'(deserializer_has_good_packet && is_request(rx_packet_q[4:0]) &&
                                 !is_remote_request(rx_packet_q))
  );

  assert_interface_node_inv_tx_message_count: assert property (
      tx_messages_pending == `INTERFACE_NODE_TX_QUEUE_COUNT(txQueues_0, CREDITS) +
        7'(dut.serializer.inProgress && is_message(serializer_packet[4:0]))
  );

  assert_interface_node_inv_tx_request_count: assert property (
      tx_requests_pending == `INTERFACE_NODE_TX_QUEUE_COUNT(txQueues_2, CREDITS) +
        7'(dut.serializer.inProgress && is_request(serializer_packet[4:0]))
  );

  assert_interface_node_inv_rx_messages_ahead: assert property (
      disable iff (rx_checks_disabled)
      tracking_rx && is_message(tracked_rx_packet[4:0]) |->
        tracked_rx_messages_ahead == (tracked_rx_queued ?
          7'(CREDIT_INDEX_WIDTH'(CREDIT_INDEX_WIDTH'(tracked_rx_slot) -
            dut.priorityQueue.queues_0.deq_ptr_value)) :
          `INTERFACE_NODE_RX_QUEUE_COUNT(queues_0, CREDITS))
  );

  assert_interface_node_inv_tx_queued_message_count: assert property (
      7'(tx_messages_queued) ==
        `INTERFACE_NODE_TX_QUEUE_COUNT(txQueues_0, CREDITS) &&
        (!tracking_tx || !is_message(tracked_tx_packet[4:0]) ||
          tracked_tx_started == tracked_tx_in_serializer &&
          (tracked_tx_in_serializer || tracked_tx_queue_position ==
            CREDIT_COUNT_WIDTH'(CREDIT_INDEX_WIDTH'(
              CREDIT_INDEX_WIDTH'(tracked_tx_slot) -
                dut.txQueues_0.deq_ptr_value))))
  );

  assert_interface_node_inv_tx_messages_ahead: assert property (
      tracking_tx && is_message(tracked_tx_packet[4:0]) |->
        tracked_tx_messages_ahead == (tracked_tx_in_serializer ? 7'd0 :
          7'(CREDIT_INDEX_WIDTH'(CREDIT_INDEX_WIDTH'(tracked_tx_slot) -
            dut.txQueues_0.deq_ptr_value)) +
          7'(dut.serializer.inProgress && is_message(serializer_packet[4:0])))
  );
  `undef INTERFACE_NODE_TX_QUEUE_COUNT

  // Ranks for the liveness proofs. A rank measures the work left until a
  // tracked packet, or a pending credit, reaches its end. Once its conditions
  // hold the rank never rises, and each step of progress lowers it, so the
  // steps cannot continue without end. prove.tcl completes each proof on a copy
  // with the node cut away, from these facts alone. A queued packet weighs more
  // than the phases it takes, so loading the serializer still lowers a rank.
  // Multiplications are written as shifts for the tools.
  function automatic logic [9:0] times_5(logic [9:0] value);
    return (value << 2) + value;
  endfunction
  function automatic logic [9:0] times_6(logic [9:0] value);
    return (value << 2) + (value << 1);
  endfunction
  function automatic logic [9:0] times_7(logic [9:0] value);
    return (value << 3) - value;
  endfunction
  `define INTERFACE_NODE_TX_QUEUE_RANK(Q, DEPTH, WIDTH) \
    (dut.Q.maybe_full && dut.Q.enq_ptr_value == dut.Q.deq_ptr_value \
       ? 10'(DEPTH) : 10'(WIDTH'(dut.Q.enq_ptr_value - dut.Q.deq_ptr_value)))
  wire [9:0] serializer_phases_left = dut.serializer.inProgress ?
    10'(3'(dut.serializer.lastBeat) - tx_phase + 3'd1) : 10'd0;
  wire serializer_has_message =
    dut.serializer.inProgress && is_message(serializer_packet[4:0]);
  wire [9:0] tx_message_queue_count =
    `INTERFACE_NODE_TX_QUEUE_RANK(txQueues_0, CREDITS, CREDIT_INDEX_WIDTH);
  wire [9:0] tx_completion_queue_count =
    `INTERFACE_NODE_TX_QUEUE_RANK(txQueues_1, 32, 5);
  wire [9:0] tx_request_queue_count =
    `INTERFACE_NODE_TX_QUEUE_RANK(txQueues_2, CREDITS, CREDIT_INDEX_WIDTH);
  `undef INTERFACE_NODE_TX_QUEUE_RANK
  wire [9:0] tx_work_pending =
    times_5(tx_message_queue_count) + times_5(tx_completion_queue_count) +
      times_5(tx_request_queue_count) + serializer_phases_left;
  wire [9:0] rx_packets_pending =
    10'(`INTERFACE_NODE_RX_QUEUE_COUNT(queues_0, CREDITS)) +
    10'(`INTERFACE_NODE_RX_QUEUE_COUNT(queues_1, 32)) +
      10'(`INTERFACE_NODE_RX_QUEUE_COUNT(queues_2, CREDITS)) +
    10'(deserializer_output_valid);
  wire [9:0] tx_message_queue_ahead =
    10'(CREDIT_INDEX_WIDTH'(CREDIT_INDEX_WIDTH'(tracked_tx_slot) -
      dut.txQueues_0.deq_ptr_value));
  wire [9:0] tx_completion_queue_ahead =
    10'(5'(tracked_tx_slot - dut.txQueues_1.deq_ptr_value));
  wire [9:0] tx_request_queue_ahead =
    10'(CREDIT_INDEX_WIDTH'(CREDIT_INDEX_WIDTH'(tracked_tx_slot) -
      dut.txQueues_2.deq_ptr_value));
  wire [9:0] ur_queue_ahead =
    10'(5'(tracked_ur_slot - dut.txQueues_1.deq_ptr_value));

  // Messages have priority, so only messages and the phases of one packet are
  // sent before a message. A completion also waits for the messages. A request
  // also waits for the URs of requests held for the remote, which are
  // themselves behind everything on the receive side.
  wire [9:0] rank_tx_message_value =
    tracked_tx_in_serializer ? serializer_phases_left :
    times_5(tx_message_queue_ahead + 10'd1) +
      (serializer_has_message ? serializer_phases_left : 10'd0);
  wire [9:0] rank_tx_completion_value =
    tracked_tx_in_serializer ? serializer_phases_left :
    times_5(tx_completion_queue_ahead + 10'd1) +
      times_5(tx_message_queue_count) + serializer_phases_left;
  wire [9:0] rank_tx_request_value =
    tracked_tx_in_serializer ? serializer_phases_left :
    times_5(tx_request_queue_ahead + 10'd1) + times_5(tx_message_queue_count) +
      times_5(tx_completion_queue_count) + serializer_phases_left +
    (ltsm_up_active ? 10'd0 :
       times_5(10'(remote_requests_queued) +
         10'(deserializer_has_remote_request)) + rx_packets_pending);

  // On the receive side everything held is sent before the end, and while URs
  // may be created the work of the transmit side delays them. A UR moves a
  // packet from the receive to the transmit side. So the receive side weighs
  // more, and even more where a freed credit is counted too.
  wire [9:0] rank_rx_other_packet_value =
    times_6(rx_packets_pending) + (ltsm_up_active ? 10'd0 : tx_work_pending);

  // Only messages are sent before a message there
  wire [9:0] rank_rx_message_value = tracked_rx_queued ?
    10'(CREDIT_INDEX_WIDTH'(CREDIT_INDEX_WIDTH'(tracked_rx_slot) -
      dut.priorityQueue.queues_0.deq_ptr_value)) :
    10'(`INTERFACE_NODE_RX_QUEUE_COUNT(queues_0, CREDITS));
  wire [9:0] rank_rx_request_value =
    !tracked_ur_created ? times_6(rx_packets_pending) + tx_work_pending :
    tracked_ur_in_serializer ? serializer_phases_left :
      times_5(ur_queue_ahead + 10'd1) + times_5(tx_message_queue_count) +
        serializer_phases_left;

  // Credit of a bad packet takes one cycle until it is counted
  wire [9:0] rank_credit_return_value =
    times_7(rx_packets_pending) + (ltsm_up_active ? 10'd0 : tx_work_pending) +
    10'(dut.rxCreditsPending) + 10'(bad_header_received_q);

  // Steps of progress are that a packet leaves the receive side to the switch
  // or as UR, that the pending completions are dropped, or that a phase is sent
  // on pl_cfg
  wire rx_progress = rxOut_valid && rxOut_ready ||
    dut.urEnq_valid && dut.urEnq_ready ||
    urRegAccess && `INTERFACE_NODE_RX_QUEUE_COUNT(queues_1, 32) != 0;

  // Dropped message shortens the queue just as a sent one does
  wire tx_queue_message_dropped =
    tx_message_dropped && !tracked_tx_in_serializer;
  wire tx_progress = txOut_valid || tx_message_dropped;

  // ACTIVE is when the rank applies, once its conditions hold, and CONDITION is
  // the same with the conditions only selected. Under CONDITION the end occurs,
  // or a step under ACTIVE, so the steps continue until the end. The cover
  // shows a trace that meets the conditions and still reaches the end, so the
  // liveness assert does not pass only for lack of such traces. DISABLED is
  // when no rule applies, as in the liveness assert.
  `define INTERFACE_NODE_RANK(NAME, DISABLED, CONDITION, ACTIVE, RANK, STEP, END) \
    wire rank_``NAME``_active = ACTIVE; \
    logic rank_``NAME``_active_q; \
    logic rank_``NAME``_stepped_q; \
    logic [9:0] rank_``NAME``_value_q; \
    always_ff @(posedge clk) \
      if (rst) begin \
        rank_``NAME``_active_q <= 1'b0; \
        rank_``NAME``_stepped_q <= 1'b0; \
        rank_``NAME``_value_q <= '0; \
      end else begin \
        rank_``NAME``_active_q <= rank_``NAME``_active; \
        rank_``NAME``_stepped_q <= rank_``NAME``_active && (STEP); \
        rank_``NAME``_value_q <= RANK; \
      end \
    wire rank_``NAME``_not_rising = \
      !(rank_``NAME``_active && rank_``NAME``_active_q) || \
      RANK <= rank_``NAME``_value_q; \
    wire rank_``NAME``_falls = \
      !(rank_``NAME``_active && rank_``NAME``_stepped_q) || \
      RANK < rank_``NAME``_value_q; \
    assert_interface_node_inv_rank_not_rising_``NAME: assert property ( \
      disable iff (DISABLED) \
      rank_``NAME``_not_rising); \
    assert_interface_node_inv_rank_falls_``NAME: assert property ( \
      disable iff (DISABLED) \
      rank_``NAME``_falls); \
    wire rank_``NAME``_condition = CONDITION; \
    wire rank_``NAME``_end_or_step = (END) || rank_``NAME``_active && (STEP); \
    assert_interface_node_rank_step_``NAME: assert property ( \
      disable iff (DISABLED) \
      rank_``NAME``_condition |-> s_eventually rank_``NAME``_end_or_step); \
    cover_interface_node_rank_end_``NAME: cover property ( \
      rank_``NAME``_active && !(END) ##[1:$] rank_``NAME``_active && (END));
  `INTERFACE_NODE_RANK(tx_message, rst,
    credit_return_selected && tracking_tx && is_message(tracked_tx_packet[4:0]),
    credit_return_selected && tracking_tx && is_message(tracked_tx_packet[4:0]),
    rank_tx_message_value,
      txOut_valid && (tracked_tx_in_serializer || serializer_has_message) ||
        tx_queue_message_dropped,
    tracked_tx_sent || tracked_tx_dropped)
  `INTERFACE_NODE_RANK(tx_completion, rst,
    tx_idle_selected && tracking_tx && is_completion(tracked_tx_packet[4:0]),
    tx_idle_active && tracking_tx && is_completion(tracked_tx_packet[4:0]),
    rank_tx_completion_value, txOut_valid || tx_queue_message_dropped,
      tracked_tx_sent)
  `INTERFACE_NODE_RANK(tx_request, rx_checks_disabled,
    tx_idle_selected && credit_return_selected &&
      (ltsm_up_selected || rx_idle_selected) && tracking_tx &&
      is_request(tracked_tx_packet[4:0]),
    tx_idle_active && credit_return_selected &&
      (ltsm_up_active || rx_idle_active) && tracking_tx &&
      is_request(tracked_tx_packet[4:0]),
    rank_tx_request_value,
      txOut_valid || tx_queue_message_dropped ||
        !ltsm_up_active && rx_progress && !tracked_tx_in_serializer,
    tracked_tx_sent)
  `INTERFACE_NODE_RANK(rx_message, rx_checks_disabled,
    tracking_rx && is_message(tracked_rx_packet[4:0]),
    tracking_rx && is_message(tracked_rx_packet[4:0]),
    rank_rx_message_value,
      rxOut_valid && rxOut_ready && is_message(rxOut_bits[4:0]),
    tracked_rx_sent || rx_blocked_by_frozen_link)
  `INTERFACE_NODE_RANK(rx_other_packet, rx_checks_disabled,
    rx_idle_selected && (ltsm_up_selected || tx_idle_selected) && tracking_rx &&
      !is_remote_request(tracked_rx_packet),
    rx_idle_active && (ltsm_up_active || tx_idle_active) && tracking_rx &&
      !is_remote_request(tracked_rx_packet),
    rank_rx_other_packet_value, rx_progress || !ltsm_up_active && tx_progress,
    tracked_rx_sent || is_discarded(tracked_rx_packet[4:0]) ||
      rx_blocked_by_frozen_link)
  `INTERFACE_NODE_RANK(rx_request, rx_checks_disabled,
    rx_idle_selected && tx_idle_selected && tracking_rx &&
      is_remote_request(tracked_rx_packet),
    rx_idle_active && tx_idle_active && tracking_rx &&
      is_remote_request(tracked_rx_packet),
    rank_rx_request_value,
    rx_progress && !tracked_ur_created || txOut_valid ||
      tx_message_dropped && !(tracked_ur_created && tracked_ur_in_serializer),
    tracked_rx_sent || tracked_ur_sent || rx_blocked_by_frozen_link)
  `INTERFACE_NODE_RANK(credit_return, rx_checks_disabled,
    rx_idle_selected && (ltsm_up_selected || tx_idle_selected) &&
      rx_credits_available != CREDIT_COUNT_WIDTH'(CREDITS),
    rx_idle_active && (ltsm_up_active || tx_idle_active) &&
      rx_credits_available != CREDIT_COUNT_WIDTH'(CREDITS),
    rank_credit_return_value, rx_progress || !ltsm_up_active && tx_progress,
    rxCreditReturn || rx_blocked_by_frozen_link)
  `undef INTERFACE_NODE_RANK

  // Receive side can stall in only a few places once lp_cfg is idle. The
  // step lemmas of that side follow from these rules alone, so prove.tcl proves
  // them with the node cut away as well.
  wire rx_ur_offered = dut.urEnq_valid;
  wire rx_output_offered = rxOut_valid || rx_ur_offered;

  assert_interface_node_inv_idle_deserializer_empty: assert property (
      disable iff (rx_checks_disabled)
      rx_idle_active |=> !deserializer_output_valid && !bad_header_received_q
  );

  // Tracked packet is behind the one offered, or is contained in its UR
  assert_interface_node_inv_idle_tracked_rx_waits_or_moves: assert property (
      disable iff (rx_checks_disabled)
      tracking_rx &&
        !(tracked_ur_created && is_remote_request(tracked_rx_packet)) |->
        deserializer_output_valid || rx_output_offered || rx_progress
  );

  assert_interface_node_inv_idle_credit_is_held: assert property (
      disable iff (rx_checks_disabled)
      rx_idle_active && rx_credits_available != CREDIT_COUNT_WIDTH'(CREDITS) |->
        dut.rxCreditsPending != '0 ||
        deserializer_output_valid || bad_header_received_q || rx_output_offered ||
          rx_progress
  );

  assert_interface_node_inv_idle_pending_credit_kept: assert property (
      disable iff (rx_checks_disabled)
      dut.rxCreditsPending != '0 && !rxCreditReturn |=>
        dut.rxCreditsPending != '0
  );

  assert_interface_node_inv_idle_offer_repeated: assert property (
      disable iff (rx_checks_disabled)
      rx_idle_active && !deserializer_output_valid && rxOut_valid &&
        !rxOut_ready |=> rx_progress ||
        (rxOut_valid ? local_request_offered == $past(local_request_offered) :
           rx_ur_offered && !$past(local_request_offered))
  );

  assert_interface_node_inv_idle_ur_waits_for_queue: assert property (
      disable iff (rx_checks_disabled)
      rx_ur_offered |->
        urRegAccess && (dut.urEnq_ready || tx_completion_queue_count != 0)
  );

  assert_interface_node_inv_idle_ur_offer_repeated: assert property (
      disable iff (rx_checks_disabled)
      rx_idle_active && !deserializer_output_valid && rx_ur_offered &&
        !dut.urEnq_ready |=>
        rx_progress || rx_ur_offered || rxOut_valid && !local_request_offered
  );

  assert_interface_node_inv_idle_tracked_ur_present: assert property (
      disable iff (rx_checks_disabled)
      tracking_rx && tracked_ur_created |->
        tracked_ur_in_serializer ? dut.serializer.inProgress :
          tx_completion_queue_count != 0
  );

  assert_interface_node_inv_idle_serializer_sends: assert property (
      dut.serializer.inProgress |-> txOut_valid
  );

  // Queue of the completions progresses without credits, as every queue
  // does eventually
  assert_interface_node_lead_tx_completion_moves: assert property (
      tx_idle_active && tx_completion_queue_count != 0 |->
        s_eventually tx_progress
  );
  `undef INTERFACE_NODE_RX_QUEUE_COUNT

endmodule

bind SidebandInterfaceNodeView sideband_interface_node_fv
  u_fv (.rx_has_bad_header_parity(), .rx_intended_with_data(),
    .rx_intended_as_completion(), .is_link_open(), .*);
