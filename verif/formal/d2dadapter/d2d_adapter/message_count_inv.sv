// Proof helpers that relate the messages that the Adapter may still start to
// the number that the pause rule still allows. Each waiting message, each
// answer that is due, a request of the local side and the capabilities use one,
// so the count never runs out.

module message_count_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int WIDTH = 8
) (
  input logic clk,
  input logic rst,

  // RDI is in Active or Retrain
  input logic rdi_up,
  input logic rdi_in_reset,
  input logic inband_pres,

  // Counts of the pause rule
  input logic [WIDTH-1:0] fresh,
  input logic [WIDTH-1:0] owed,
  input logic message_starts,
  input logic message_comes,
  input logic link_changes,

  // Messages that the link manager has queued and that haven't started, and the
  // ones that start now
  input logic [KINDS-1:0] waits,
  input logic [KINDS-1:0] started,

  // In the buffer, in the queue or at its first word
  input logic [KINDS-1:0] inside_now,

  // Next packet for `lp_cfg`, and the one that is being sent
  input logic next_valid,
  input packet_t next_packet,
  input logic out_busy,
  input packet_t out_packet,

  // Request of the remote has arrived and its answer isn't queued yet. The
  // bits are Active, power, parity, LinkReset and Disabled.
  input logic [4:0] answer_pending,

  // No request of the local side is in flight or open, so the next may follow
  input logic request_free,

  // State that the requester keeps for its requests for Active, LinkReset
  // and Disabled
  input logic [2:0] request_sent,
  input logic [2:0] request_left,
  input logic [2:0] request_answered,
  input logic power_sent,

  // FDI is in a down state, and has been since before the last Reset of RDI
  input logic lsm_down,
  input logic reset_seen,

  // Flags of the senders for what they have queued
  input logic [KINDS-1:0] flags,

  // Exchange has queued its capabilities, and they were sent
  input logic caps_queued,
  input logic caps_sent,

  // Capabilities of both sides were compared
  input logic resolved,
  input logic rdi_goes_down,
  input logic link_ending,
  input logic asks_active,

  // PHY has received a request for Active in this state of RDI
  input logic active_asked,

  // Capabilities of this Link have started
  input logic caps_started,

  // Capabilities of the remote have arrived
  input logic caps_received,

  // Exchange has ended, or FDI is in a state that only follows an exchange
  input logic exchange_over,

  // Capabilities of this Link haven't been queued yet
  input logic caps_pending
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int SUM_WIDTH = WIDTH + 1;
  typedef logic [SUM_WIDTH-1:0] sum_t;

  // Next Link is detected in Reset, by a `pl_inband_pres` that isn't that
  // of the last Link
  logic old_pres_q, rdi_up_q;
  logic link_comes_q, going_q;
  wire old_pres = inband_pres && (!rdi_in_reset || old_pres_q);
  wire link_starts = rdi_in_reset && inband_pres && !old_pres;

  // Message takes two clocks from the pins to the link manager
  logic [2:1] in_pipe;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {link_comes_q, going_q, old_pres_q, rdi_up_q, in_pipe} <= '0;
    end else begin
      link_comes_q <= link_starts;
      going_q <= rdi_up && (going_q || lsm_down && !reset_seen);
      {old_pres_q, rdi_up_q} <= {old_pres, rdi_up};
      in_pipe <= {in_pipe[1], message_comes};
    end
  end

  // All kinds except the requests and the capabilities are answers
  localparam logic [KINDS-1:0] OWN = KINDS'(5'h1F) | KINDS'(1'b1) << 8;

  // Exchange of this Link ends when FDI goes down
  wire caps_due = caps_pending && !going_q;
  wire sum_t own = sum_t'($countones(waits & OWN)) +
    sum_t'(request_free) + sum_t'(caps_due);
  wire sum_t pending = sum_t'($countones(waits & ~OWN)) +
    sum_t'($countones(answer_pending));
  wire sum_t answers = pending + sum_t'(in_pipe[1]) + sum_t'(in_pipe[2]);

  // Capabilities of the remote get no answer, so they leave one message
  // spare. It covers a request for Active that a down state of FDI cuts off, as
  // the next request may follow that one.
  wire spare = caps_received && !going_q;
  wire sum_t left = sum_t'(fresh) + sum_t'(owed);
  wire enough_up = left >= own + answers + sum_t'(spare);

  assert_message_count_inv_count_place: assert property (inband_pres && $past(inband_pres) |->
    (inside_now & ~waits) == '0);

  // Every message comes from the link manager, as the Adapter sends no credits
  // on their own
  assert_message_count_inv_count_next_kind: assert property (
      next_valid && is_message(opcode(next_packet)) |-> kind(next_packet) != '0
  );

  assert_message_count_inv_count_out_kind: assert property (
      out_busy && is_message(opcode(out_packet)) |-> kind(out_packet) != '0
  );

  assert_message_count_inv_count_start_inside: assert property (
      message_starts |-> inside_now != '0
  );

  // Message that was loaded as `pl_inband_pres` fell may still start a clock
  // later
  assert_message_count_inv_count_start_known: assert property (
      message_starts |-> waits != '0 || link_changes || $past(link_changes)
  );

  assert_message_count_inv_count_up_from_new: assert property (
      rdi_up && !rdi_up_q |-> link_comes_q
  );

  assert_message_count_inv_count_no_stale: assert property (rdi_in_reset |-> !old_pres);

  assert_message_count_inv_count_none_waits: assert property (link_starts |-> waits == '0);

  assert_message_count_inv_count_none_starts: assert property (
      link_starts |-> !message_starts
  );

  // With `pl_inband_pres` low the Link has ended and no new message of it is
  // queued, so the count matters only while it is high
  assert_message_count_inv_count_sent_queued: assert property (caps_sent |-> caps_queued);

  // Result may remain briefly after its Link.
  // assert_adapter_exchange_no_stale_result proves that the next Link never
  // uses it.
  assert_message_count_inv_count_resolved_sent: assert property (resolved |-> caps_sent);

  assert_message_count_inv_count_down_restarted: assert property (
      lsm_down && $past(lsm_down) |-> !caps_queued
  );

  // Down state of RDI holds until FDI has followed, which ends the
  // exchange, and nothing is requested from RDI before that
  assert_message_count_inv_count_kept_ending: assert property (
      !rdi_up && caps_queued |->
        rdi_goes_down || link_ending || $rose(lsm_down)
  );

  assert_message_count_inv_count_ending_quiet: assert property (
      rdi_in_reset && link_ending && $past(rdi_in_reset && link_ending) |->
        !asks_active
  );

  assert_message_count_inv_count_ending_unasked: assert property (
      rdi_in_reset && link_ending && $past(rdi_in_reset && link_ending) |->
        !active_asked
  );

  // Nothing of the last exchange remains when RDI comes up
  assert_message_count_inv_count_rise_empty: assert property (
      rdi_up && !rdi_up_q |-> !caps_queued
  );

  assert_message_count_inv_count_sent_started: assert property (
      rdi_up && caps_sent |-> caps_started
  );

  assert_message_count_inv_count_active_after: assert property (
      rdi_up && inband_pres && !going_q && (request_sent[0] || exchange_over) |->
        caps_received && caps_queued
  );

  assert_message_count_inv_count_caps_queued: assert property (
      rdi_up && inband_pres && !lsm_down && (flags[8] || waits[8]) |->
        caps_queued
  );

  // Rules without the count. Only a message of the remote causes an answer or
  // allows the next request, only a change of the Link causes one of this die,
  // and a message that starts no longer waits.
  assert_message_count_inv_count_requested: assert property (
      (request_answered & ~request_sent) == '0
  );

  assert_message_count_inv_count_no_power: assert property (
      waits[4:3] == '0 && !power_sent
  );

  assert_message_count_inv_count_flags: assert property (
      rdi_up && inband_pres |-> (waits & ~flags) == '0
  );

  // FDI leaves the down state of this Link only once RDI has gone down
  assert_message_count_inv_count_down_stays: assert property (
      rdi_up && $past(rdi_up && lsm_down && !reset_seen) |-> lsm_down
  );

  assert_message_count_inv_count_down_empty: assert property (
      lsm_down && reset_seen && inband_pres |-> waits[2:0] == '0
  );

  assert_message_count_inv_count_down_no_caps: assert property (
      lsm_down && reset_seen && inband_pres && rdi_up |->
        !waits[8] && !flags[8] && request_sent == '0
  );

  assert_message_count_inv_count_not_left: assert property (
      (waits[2:0] & request_left) == '0 && (waits[2:0] & request_answered) == '0
  );

  assert_message_count_inv_count_still_sent: assert property (
      rdi_up && inband_pres |-> (waits[2:1] & ~request_sent[2:1]) == '0
  );

  assert_message_count_inv_count_one_request: assert property (rdi_up && inband_pres |->
    sum_t'($countones(waits[4:0])) + sum_t'(request_free) <= sum_t'(1));

  assert_message_count_inv_count_one_caps: assert property (
      rdi_up && inband_pres |-> !(waits[8] && caps_due)
  );

  assert_message_count_inv_count_own: assert property (
      rdi_up && inband_pres |-> own <= sum_t'(2)
  );

  assert_message_count_inv_count_going_down: assert property (
      rdi_up && inband_pres && going_q |-> lsm_down && !reset_seen
  );

  assert_message_count_inv_count_new_pending: assert property (
      pending + sum_t'($past(|(started & waits & ~OWN))) <=
        $past(pending) + sum_t'($past(in_pipe[2]))
  );

  assert_message_count_inv_count_new_answer: assert property (
      pending + sum_t'(spare) + sum_t'($past(|(started & waits & ~OWN))) <=
        $past(pending + sum_t'(spare)) + sum_t'($past(in_pipe[2]))
  );

  assert_message_count_inv_count_new_own: assert property (
      rdi_up && inband_pres && $past(rdi_up && !link_changes) |->
        own + pending + sum_t'(spare) + sum_t'($past(|(started & waits))) <=
          $past(own + pending + sum_t'(spare)) + sum_t'($past(in_pipe[2]))
  );

  assert_message_count_inv_count_one_kind: assert property (
      message_starts == |started && $onehot0(started)
  );

  // New Link doesn't change the answers, so all that are due stay covered.
  // The parts depend on each other a cycle earlier, so they are one property.
  assert_message_count_inv_count_enough: assert property (
      fresh <= WIDTH'(2) && sum_t'(owed) >= answers + sum_t'(spare) &&
      left >= sum_t'($countones(waits & OWN)) + answers + sum_t'(spare) &&
      (!(rdi_up && inband_pres) || enough_up)
  );

endmodule
