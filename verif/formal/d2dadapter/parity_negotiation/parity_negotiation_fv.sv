// Checks how two Adapters agree on parity between the flits. A side that sends
// parity requests it in each Retrain and waits for the answer. The other side
// sends one answer for each request, and an Ack only once it is ready.

module parity_negotiation_fv
  import verif_cfg_pkg::*;
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [23:0] timeout_cycles,
  input logic tx_enable,
  input logic rx_enable,
  input logic [2:0] inserts,
  input logic has_flits,
  input logic in_retrain,
  input logic retrain_starts,
  input logic link_over,
  input logic goes_down,
  input logic rdi_up,
  input logic link_gone,
  input logic rx_valid,
  input logic [127:0] rx_packet,
  input logic tx_valid,
  input logic [127:0] tx_packet,
  input logic tx_ready,
  input logic tx_left,
  input logic [63:0] tx_left_header,
  input logic tx_next,
  input logic [63:0] tx_next_header,
  input logic tx_dropped,
  input logic tx_drop,
  input logic follows,
  input logic tx_on,
  input logic rx_on,
  input logic [2:0] inserts_used,
  input logic holds,
  input logic nak_received,
  input logic timed_out,

  // Undriven, high when the mainband takes the setting
  input logic takes_setting
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  //////////////
  // Messages //
  //////////////
  function automatic logic is_req(input packet_t p);
    return is_msg(p, CODE_PARITY_REQ, 8'h00);
  endfunction
  function automatic logic is_ack(input packet_t p);
    return is_msg(p, CODE_PARITY_RSP, SUB_PARITY_ACK);
  endfunction
  function automatic logic is_nak(input packet_t p);
    return is_msg(p, CODE_PARITY_RSP, SUB_PARITY_NAK);
  endfunction
  wire rx_req = rx_valid && is_req(rx_packet);
  wire rx_regular = rx_valid && msginfo(rx_packet) == INFO_REGULAR;
  wire rx_ack = rx_regular && is_ack(rx_packet);
  wire rx_nak = rx_regular && is_nak(rx_packet);
  wire rx_stall = rx_valid && msginfo(rx_packet) == INFO_STALL &&
    (is_ack(rx_packet) || is_nak(rx_packet));
  wire taken = tx_valid && tx_ready;

  /////////////////
  // Environment //
  /////////////////
  // State of RDI. The Link can end and RDI can become unreachable at any time.
  assume_parity_negotiation_retrain_start_is_rising_edge: assume property (
      retrain_starts == (in_retrain && !$past(in_retrain))
  );

  assume_parity_negotiation_no_retrain_in_reset: assume property (
    @(posedge clk) disable iff (0)
    !rst || !in_retrain && !retrain_starts);

  // Link that is lost has ended before the next one starts
  logic was_over;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was_over <= 1'b0;
    else was_over <= link_gone && (was_over || link_over);
  end

  assume_parity_negotiation_link_loss_ends_link: assume property (
      ##1 $fell(link_gone) |-> link_over || was_over || $past(link_over)
  );

  assume_parity_negotiation_format_changes_only_when_link_down: assume property
      (
      ##1 !$stable(has_flits) |-> has_flits ? $past(!in_retrain) :
      link_over || $past(link_over)
  );

  assume_parity_negotiation_timeout_setting_stable: assume property (
    ##1 $stable(timeout_cycles));

  // Queue toward RDI. It holds each kind of message at most once. A message
  // is sent, or is dropped as the next one, or is removed with the Link.
  logic req_queued, ack_queued, nak_queued;
  wire any_left_req = tx_left && is_req(packet_t'(tx_left_header));
  wire left_req = any_left_req && req_queued;
  wire left_ack =
    tx_left && is_ack(packet_t'(tx_left_header)) && ack_queued;
  wire left_nak =
    tx_left && is_nak(packet_t'(tx_left_header)) && nak_queued;
  wire next_req = tx_next && is_req(packet_t'(tx_next_header));
  wire next_ack = tx_next && is_ack(packet_t'(tx_next_header));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {req_queued, ack_queued, nak_queued} <= '0;
    end else begin
      req_queued <= taken && is_req(tx_packet) || req_queued && !left_req &&
        !tx_dropped && !(tx_drop && next_req);
      ack_queued <= taken && is_ack(tx_packet) || ack_queued && !left_ack &&
        !tx_dropped && !(tx_drop && next_ack);
      nak_queued <= taken && is_nak(tx_packet) || nak_queued && !left_nak &&
        !tx_dropped;
    end
  end

  // Message that is being sent while the Link ends can be reported after
  // that. RDI doesn't return before the Link has ended.
  assume_parity_negotiation_rdi_absent_until_link_over: assume property (
      tx_dropped && !link_over |=> tx_dropped || link_over
  );

  assume_parity_negotiation_sent_message_is_parity_message: assume property (
      tx_left |-> any_left_req ||
        is_msg(packet_t'(tx_left_header), CODE_PARITY_RSP, SUB_PARITY_ACK) ||
        is_msg(packet_t'(tx_left_header), CODE_PARITY_RSP, SUB_PARITY_NAK)
  );

  assume_parity_negotiation_sent_message_was_queued: assume property (
      tx_left && !link_over && !tx_dropped |-> left_req || left_ack || left_nak
  );

  assume_parity_negotiation_next_message_was_queued: assume property (
    tx_next && !tx_dropped |->
    next_req && req_queued || next_ack && ack_queued ||
    nak_queued && is_nak(packet_t'(tx_next_header)));

  // Each kind is queued only once, so the message that was sent isn't also the
  // next one
  assume_parity_negotiation_sent_message_is_not_next: assume property (tx_left && tx_next |->
    !(left_req && next_req) && !(left_ack && next_ack));

  // No message stays queued past the end of a Link
  assume_parity_negotiation_link_end_empties_queue: assume property (
      $fell(link_over) |->
      !req_queued && !ack_queued && !nak_queued
  );

  // Mainband takes a new setting after any time and reports when it has it
  wire [4:0] setting = {tx_on, rx_on, inserts_used};
  logic [4:0] applied;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) applied <= '0;
    else if (takes_setting) applied <= setting;
  end

  assume_parity_negotiation_applied_flag_matches_setting: assume property (
    follows |-> applied == setting);

  assume_parity_negotiation_setting_stays_applied: assume property (
      ##1 $past(follows) && $stable(setting) |-> follows
  );

  // In the spec the remote sends one request and waits in Retrain for the
  // answer. A remote that breaks this is allowed as well. Rules that need a
  // compliant remote check `remote_kept` or `remote_keeps`.
  logic remote_waits;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      remote_waits <= 1'b0;
    end else begin
      remote_waits <= !link_gone &&
        (rx_req || remote_waits && !left_ack && !left_nak);
    end
  end
  logic remote_kept;
  wire remote_keeps = remote_kept && !(rx_req && remote_waits) &&
    !($fell(in_retrain) && !link_over && ($past(remote_waits) || remote_waits));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) remote_kept <= 1'b1;
    else remote_kept <= remote_keeps;
  end

  // No request arrives over a Link that isn't up, but some can still arrive
  // from the old Link
  assume_parity_negotiation_remote_request_needs_link: assume property (
      rx_req |-> !link_over || link_gone
  );

  // Local Adapter doesn't request Active before that, so RDI stays in
  // Retrain whatever the remote does
  assume_parity_negotiation_retrain_left_only_when_both_ready: assume property (
      $fell(in_retrain) && !link_over |-> !$past(holds)
  );

  ///////////////////
  // Local request //
  ///////////////////
  function automatic logic fits(input logic [2:0] code);
    return code < 3 && (64 << code) >= N_BYTES;
  endfunction

  // Software setting when RDI entered Retrain
  logic set_tx, set_rx;
  logic [2:0] set_inserts;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {set_tx, set_rx, set_inserts} <= '0;
    else if (retrain_starts) begin
      {set_tx, set_rx, set_inserts} <= {tx_enable, rx_enable, inserts};
    end
  end
  wire wants = set_tx && has_flits && fits(set_inserts);
  wire retrains = in_retrain && !retrain_starts && !link_over;

  // These belong to the current Retrain
  logic asked, sent, answered, accepted;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {asked, sent, answered, accepted} <= '0;
    else if (retrain_starts || link_over) begin
      {asked, sent, answered, accepted} <= '0;
    end else begin
      if (taken && is_req(tx_packet)) asked <= 1'b1;
      if (any_left_req && asked) sent <= 1'b1;
      if (retrains && sent && !answered && (rx_ack || rx_nak)) begin
        answered <= 1'b1;
        accepted <= rx_ack;
      end
    end
  end
  wire answer_now = retrains && sent && !answered && (rx_ack || rx_nak);

  wire sends_req = tx_valid && is_req(tx_packet);

  assert_parity_negotiation_request_only_when_enabled: assert property (
    sends_req |->
    retrains && wants && !asked && follows);

  assert_parity_negotiation_request_has_regular_msginfo: assert property (
    sends_req |->
    msginfo(tx_packet) == INFO_REGULAR);

  // No parity is sent without an Ack to the request of the current Retrain
  assert_parity_negotiation_tx_parity_needs_ack: assert property (
    tx_on |-> accepted);

  assert_parity_negotiation_ack_enables_tx_parity: assert property (
      accepted && !link_over |-> tx_on
  );

  assert_parity_negotiation_tx_parity_off_at_retrain: assert property (
    retrain_starts |=> !tx_on);

  assert_parity_negotiation_nak_reported: assert property (
      nak_received == (answer_now && rx_nak)
  );

  // Request is sent as soon as the mainband has parity off and the last
  // request has left the queue. Only answers to the remote have priority.
  wire can_ask = retrains && wants && !asked && !link_over && follows &&
    !req_queued && !tx_dropped;

  assert_parity_negotiation_request_sent: assert property (
      can_ask ##1 can_ask |-> sends_req || tx_valid && !is_req(tx_packet)
  );

  assert_parity_negotiation_insert_size_matches_setting: assert property (
    tx_on || rx_on |->
    inserts_used == set_inserts && fits(inserts_used) &&
    (has_flits || link_over));

  // Mainband assumes these rules. Each direction is off in the mainband
  // before a new setting starts.
  logic off_followed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) off_followed <= 1'b0;
    else off_followed <= !retrain_starts && !tx_on && (follows || off_followed);
  end

  assert_parity_negotiation_insert_count_changes_only_when_off: assert property
      (
      ##1 !$stable(inserts_used) |-> !tx_on && !rx_on
  );

  assert_parity_negotiation_tx_enable_rises_only_when_applied: assert property (
      ##1 $rose(tx_on) |-> $past(follows || off_followed)
  );

  assert_parity_negotiation_rx_enable_rises_only_when_applied: assert property (
    ##1 $rose(rx_on) |-> $past(follows));

  // Request belongs to its own Retrain. If it is still queued when the next
  // one begins or the Link ends, it isn't sent to the remote.
  logic req_is_old;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) req_is_old <= 1'b0;
    else req_is_old <= req_queued && !left_req && !tx_dropped &&
      (retrain_starts || link_over || req_is_old);
  end

  wire req_is_next = next_req && req_queued && !tx_dropped;

  assert_parity_negotiation_old_request_dropped: assert property (
      req_is_next && req_is_old |-> tx_drop
  );

  assert_parity_negotiation_new_request_not_dropped: assert property (
      req_is_next && !req_is_old |-> !tx_drop
  );

  // RDI stays in Retrain until the answer has arrived and the mainband has the
  // setting
  assert_parity_negotiation_retrain_held_until_answer: assert property (
      retrains && wants && !answered |-> holds
  );

  assert_parity_negotiation_retrain_held_from_first_cycle: assert property (
    retrain_starts |-> holds);

  assert_parity_negotiation_setting_applied_when_wait_ends: assert property (
      in_retrain && $fell(holds) |-> $past(follows)
  );

  // Gates open based on this, so the mainband still has the setting once
  // RDI is Active again
  assert_parity_negotiation_setting_applied_before_active: assert property (
      ##2 $fell(in_retrain) && !link_over && !$past(link_over) && !link_gone &&
      remote_keeps |->
      follows && $past(follows) && $past(follows, 2)
  );

  // Parity of the remote never delays this side, and a side that sends no
  // parity doesn't wait
  assert_parity_negotiation_no_wait_without_local_request: assert property (
      retrains && !wants && follows ##1 retrains && follows |=>
      !holds || !retrains
  );

  assert_parity_negotiation_wait_ends_after_answer: assert property (
      retrains && answered && follows ##1 retrains && follows |=>
      !holds || !retrains
  );

  // Time that the remote takes for its answer, restarted by each Stall. It
  // starts once the request can be sent, as the remote has no influence before
  // that.
  localparam int SHORT = 4;
  logic could_ask;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) could_ask <= 1'b0;
    else could_ask <= retrains && (could_ask || wants && follows);
  end
  wire remote_owes = retrains && wants && !answered && !goes_down &&
    (could_ask || follows);
  logic [23:0] owes_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      owes_for <= '0;
    end else begin
      owes_for <= !remote_owes || any_left_req || rx_stall ||
        answer_now ? '0 :
        owes_for + 24'(owes_for != '1);
    end
  end

  assert_parity_negotiation_timeout_not_early: assert property (timed_out |->
    remote_owes && timeout_cycles != 0 && owes_for >= timeout_cycles);

  assert_parity_negotiation_timeout_not_late: assert property (
      remote_owes && timeout_cycles != 0 && owes_for >= timeout_cycles |->
      timed_out
  );

  assert_parity_negotiation_no_timeout_during_link_down: assert property (
    goes_down |-> !timed_out);

  ////////////////////
  // Remote request //
  ////////////////////
  wire answers_ack = taken && is_ack(tx_packet);
  wire answers_nak = taken && is_nak(tx_packet);
  logic owed;

  // Ack from a lost Link answers a request that no longer counts
  logic ack_is_old;
  wire ack_taken_back = tx_drop && next_ack && ack_queued && !ack_is_old;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) ack_is_old <= 1'b0;
    else ack_is_old <= link_gone || ack_queued && ack_is_old;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      owed <= 1'b0;
    end else begin
      owed <= !link_gone && (rx_req || ack_taken_back ||
        owed && !answers_ack && !answers_nak);
    end
  end

  // One answer for each request, and none without a request
  assert_parity_negotiation_one_answer_per_request: assert property (
      tx_valid && (is_ack(tx_packet) || is_nak(tx_packet)) |->
      owed && msginfo(tx_packet) == INFO_REGULAR
  );

  // With an Ack this side is ready to count every byte that follows
  assert_parity_negotiation_ack_only_when_ready: assert property (
      tx_valid && is_ack(tx_packet) |-> retrains && set_rx && has_flits &&
      fits(set_inserts) && rx_on && follows
  );

  assert_parity_negotiation_no_nak_after_ready: assert property (
      tx_valid && is_nak(tx_packet) |-> !(rx_on && in_retrain)
  );

  // Nak needs a reason. The software setting counts until a Retrain has
  // sampled its own, and a request that can't wait any longer is refused as
  // well.
  wire takes_parity = has_flits && (in_retrain && !retrain_starts ?
    set_rx && fits(set_inserts) : rx_enable && fits(inserts));
  logic [23:0] owed_since;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      owed_since <= '0;
    end else begin
      owed_since <= !owed || link_over ? '0 :
        owed_since + 24'(owed_since != '1);
    end
  end

  assert_parity_negotiation_nak_only_when_not_ready: assert property (
      tx_valid && is_nak(tx_packet) && remote_kept |->
      !takes_parity || goes_down ||
      timeout_cycles != 0 && owed_since >= (timeout_cycles >> 1)
  );

  // No parity is received without a request and its Ack in this Retrain
  logic acked, had_req;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {acked, had_req} <= '0;
    else if (retrain_starts || link_over) begin
      acked <= 1'b0;
      had_req <= owed || rx_req || ack_taken_back;
    end else begin
      if (left_ack) acked <= 1'b1;
      if (rx_req || ack_taken_back) had_req <= 1'b1;
    end
  end

  assert_parity_negotiation_rx_parity_needs_request: assert property (
      rx_on && remote_kept |-> had_req
  );

  assert_parity_negotiation_rx_parity_set_only_in_retrain: assert property (
    $rose(rx_on) |-> $past(retrains));

  assert_parity_negotiation_rx_parity_off_at_retrain: assert property (
    retrain_starts |=> !rx_on);

  assert_parity_negotiation_rx_parity_stable_until_retrain: assert property (
      ##1 $fell(rx_on) |-> $past(retrain_starts || link_over)
  );

  // RDI enters Active with `rx_on` only once the Ack was sent to the remote
  assert_parity_negotiation_active_only_after_ack_sent: assert property (
      $fell(in_retrain) && !link_over && !$past(link_over) && !link_gone &&
      rx_on && remote_keeps |-> acked
  );

  // Ack from an older Retrain is dropped and never sent in a new one
  assert_parity_negotiation_ack_belongs_to_this_retrain: assert property (
      left_ack && retrains && !link_gone && remote_kept |-> rx_on
  );

  // Each request is answered whatever RDI does, within half of the shortest
  // time that the remote waits. Only the end of the Link leaves a request
  // without an answer, as no more messages are sent over it. A PMNAK can go
  // first, and the first clock of a Retrain has no answer.
  logic [2:0] owed_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      owed_for <= '0;
    end else begin
      owed_for <= !owed || link_gone || link_over || !rdi_up ||
        !tx_ready || nak_queued || ack_queued || rx_on && !follows ? '0 :
        owed_for + 3'(owed_for != '1);
    end
  end

  assert_parity_negotiation_request_answered_in_time: assert property (
      timeout_cycles == SHORT && remote_keeps |-> owed_for <= 3'(SHORT / 2 + 4)
  );

  ////////////
  // Covers //
  ////////////
  cover_parity_negotiation_both_directions_agreed: cover property (
    $fell(in_retrain) && tx_on && rx_on);

  cover_parity_negotiation_request_refused: cover property (
    nak_received ##[1:$] $fell(in_retrain));

  cover_parity_negotiation_second_agreement: cover property (
      tx_on && !in_retrain ##[1:$] in_retrain && !tx_on && follows
      ##[1:$] tx_on && !in_retrain
  );

  cover_parity_negotiation_timeout: cover property (timed_out);

  cover_parity_negotiation_request_before_retrain_acked: cover property (
      owed && !in_retrain ##[1:$] left_ack
  );

  cover_parity_negotiation_request_after_wait_ended: cover property (
      rx_req && retrains && !holds ##[1:$] left_ack
  );

  cover_parity_negotiation_request_refused_before_retrain: cover property (
      owed && !in_retrain && rx_enable ##[1:$] left_nak && !in_retrain
  );

  cover_parity_negotiation_queued_request_dropped: cover property (
    tx_drop && next_req);

endmodule

bind ParityNegotiationView parity_negotiation_fv u_fv (.takes_setting(), .*);
