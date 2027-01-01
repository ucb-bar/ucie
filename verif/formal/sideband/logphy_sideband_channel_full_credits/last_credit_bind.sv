// With no credit left, one is returned whatever our Adapter sends. Requests can
// hold only a few of the credits, so a message has one of them, and messages
// have priority over everything else. That there are few depends on a rule for
// the remote. It has no more requests open than its four end to end credits
// (7.1.3.3).
module last_credit_props #(
  // Turns until the message leaves its queue, which are packets that the link
  // takes, and cycles while the remote is unreachable
  parameter int TURNS = 24,
  parameter int RETURN_CYCLES = 12
) (
  input logic clk,
  input logic rst,

  // RDI's pins
  input logic credit_return,
  input logic none_left,
  input logic [3:0] rdi_state,

  // Free and fixed. The Adapter's clocks may take arbitrarily long to start.
  input logic long_hold,

  // Each of these is a guarantee of another block or of the spec
  input logic calm,
  input logic packet_mode,
  input logic unreachable,
  input logic frozen,
  input logic link_open,
  input logic raw_settled,
  input logic credits_out,
  input logic local_request,
  input logic local_pending,

  // Credit is in flight, and the cycles until it arrives
  input logic pending,
  input logic [5:0] pending_left,
  input logic chance,
  input logic message_there,
  input logic [5:0] turns_left
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // While the sideband is closed it carries packets but accepts no new one.
  // That ends in RESET, unless RDI goes to LinkError again. link_training_sm
  // proves that with assert_sideband_shut_open_in_link_error and
  // assert_sideband_shut_reaches_raw_mode.
  localparam logic [3:0] STS_LINKERROR = 4'b1010;
  wire closed = frozen && packet_mode;
  logic [3:0] rdi_state_q;
  wire to_linkerror = rdi_state == STS_LINKERROR &&
    rdi_state_q != STS_LINKERROR;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rdi_state_q <= '0;
    else rdi_state_q <= rdi_state;
  end

  assume_last_credit_closed_sideband_eventually_ends: assume property (
      closed |-> s_eventually (!packet_mode || to_linkerror)
  );

  // Our own Adapter has no request for our Physical Layer, see
  // assert_mailbox_request_addressed_to_remote_registers
  assume_last_credit_no_local_request: assume property (!local_request);

  assert_last_credit_no_local_request_pending: assert property (!local_pending);

  wire waits = none_left && !pending;
  wire turn = link_open && chance || raw_settled;
  wire between = !link_open && !closed && !raw_settled;
  logic [5:0] turns, between_for, pending_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {turns, between_for, pending_for} <= '0;
    end else begin
      turns <= !waits ? '0 : turns + 6'(turn && turns != '1);
      between_for <= !between ? '0 :
        between_for + 6'(between_for != '1);
      pending_for <= !pending || credit_return ? '0 :
        pending_for + 6'(pending_for != '1);
    end
  end

  assert_last_credit_message_waits_while_none_left: assert property (
    calm && waits |-> message_there);

  assert_last_credit_message_turns_bounded: assert property (
      calm && waits |-> 7'(turns) + 7'(turns_left) <= 7'(TURNS)
  );

  assert_last_credit_time_between_modes_bounded: assert property (
    between_for <= 6'd4);

  assert_last_credit_no_packet_mode_before_raw_settled: assert property (
      calm && !packet_mode && !raw_settled |=> !packet_mode
  );

  assert_last_credit_stays_reachable_in_packet_mode: assert property (
      packet_mode && !unreachable |=> !unreachable || !packet_mode
  );

  assert_last_credit_pending_return_arrives_in_time: assert property (
      !long_hold && pending && !credit_return |->
        7'(pending_for) + 7'(pending_left) <= 7'(RETURN_CYCLES)
  );

  assert_last_credit_pending_return_held: assert property (
      pending && !credit_return |=> pending
  );

  assert_last_credit_none_left_until_return: assert property (
      none_left && !credit_return |=> none_left
  );

  // Rule for the Adapter
  assert_last_credit_eventually_returned: assert property (
      none_left && !long_hold && calm |->
        s_eventually (credit_return || to_linkerror)
  );

  // No credit is returned that the Adapter hasn't used before
  assert_last_credit_return_only_for_spent_credit: assert property (
    credit_return |-> credits_out);

  cover_last_credit_last_spent_credit_returned: cover property (
    credit_return ##1 !credits_out);

  cover_last_credit_return_while_link_open: cover property (
      waits && link_open && !credit_return ##1 credit_return
  );

  // Queue empties from the first cycle of RAW mode on
  cover_last_credit_return_in_raw_mode: cover property (
      waits && !packet_mode ##[1:4] !packet_mode && credit_return
  );

  cover_last_credit_packet_mode_ends_after_closed: cover property (
      waits && closed ##[1:$] !packet_mode
  );

endmodule

bind logphy_sideband_channel_fv last_credit_props #(
  .RETURN_CYCLES(MAX_TX_HOLD_CYCLES + 4)) u_last (
  .clk, .rst, .credit_return(rdi_rxCreditReturn),
  .none_left(lp_cfg_credits_available == '0), .rdi_state(rdi_sts),
  .long_hold(tx_hold_unbounded), .calm(link_traffic_bounded),
      .packet_mode(link_ctrl_txMode),
  .unreachable(urRegAccess), .frozen(link_ctrl_freezeAcceptingPackets),
  .link_open(adapter_tx_allowed), .raw_settled(inv_rdi_node_in_raw_mode),
  .credits_out(lp_cfg_credits_available !=
      $bits(lp_cfg_credits_available)'(CREDITS)),
  .local_request(lp_cfg_loopback_request),
      .local_pending(loopback_requests_pending != '0),
  .pending(dut.rdiIntfNode.rxCreditsPending != '0),
  .pending_left(!rdi_activity ? 6'(MAX_TX_HOLD_CYCLES + 3) :
    rdi_txHold ? 6'(MAX_TX_HOLD_CYCLES + 2) - 6'(tx_hold_cycles) : 6'd1),
  .chance(serializer_ready),
      .message_there(inv_messages_from_rdi_remaining != '0),

  // Message that is still arriving may be passed until it has fully arrived,
  // and then the packet in the link's buffer and one of the training logic go
  // first
  .turns_left((inv_messages_from_rdi != '0 ?
      6'd0 : 6'd2 * 6'(inv_phases_until_message_collected) +
      6'(inv_phases_until_message_collected)) +
    6'(inv_skid_buffer_full) + 6'(inv_arbiter_last_granted !=
        LTSM_GRANTED_LAST) + 6'd1));
