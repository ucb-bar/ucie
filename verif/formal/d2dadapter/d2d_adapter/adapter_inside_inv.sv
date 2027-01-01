// Proof helpers about internal state that the full proofs depend on. None is a
// rule of the spec, and each is proven itself. This is the only file that uses
// internal signals of the block, and its bind connects all of them.

// Messages between the two Adapters, one bit for each kind
package link_message_pkg;
  import sideband_packet_pkg::*;

  localparam int KINDS = 13;

  // Local Active request, and the local response to that of the remote
  localparam logic [KINDS-1:0] ACTIVE_KINDS = KINDS'(1'b1) | KINDS'(1'b1) << 5;

  // For any destination
  function automatic logic [KINDS-1:0] any_kind(packet_t p);
    logic asks, answers;
    asks = opcode(p) == OP_MESSAGE && msgcode(p) == CODE_ADAPTER0_REQ;
    answers = opcode(p) == OP_MESSAGE && msgcode(p) == CODE_ADAPTER0_RSP;
    return {
      is_msg(p, CODE_PARITY_RSP, SUB_PARITY_NAK),
      answers && msgsubcode(p) == SUB_PMNAK,
      answers && msgsubcode(p) == SUB_L2,
      answers && msgsubcode(p) == SUB_L1,
      is_msg_64(p, CODE_ADV_CAP, SUB_CAP_ADAPTER),
      answers && msgsubcode(p) == SUB_DISABLE,
      answers && msgsubcode(p) == SUB_LINKRESET,
      answers && msgsubcode(p) == SUB_ACTIVE,
      asks && msgsubcode(p) == SUB_L2,
      asks && msgsubcode(p) == SUB_L1,
      asks && msgsubcode(p) == SUB_DISABLE,
      asks && msgsubcode(p) == SUB_LINKRESET,
      asks && msgsubcode(p) == SUB_ACTIVE};
  endfunction

  // FDI may also request the registers of a management spoke
  function automatic logic is_access(logic [4:0] op);
    return is_request(op) || is_dms(op);
  endfunction

  // Bit 2 of a destination marks the remote
  function automatic logic goes_away(packet_t p);
    return (dstid(p) & ID_REMOTE_REQUEST) != '0;
  endfunction

  // Packet has a credit for the remote, or it is the message that returns
  // some
  function automatic logic gives_back(packet_t p);
    return goes_away(p) && (is_message(opcode(p)) ?
      is_msg(p, CODE_NOP, '0) : credit_return(p));
  endfunction

  // Completion for the remote returns the credit of its request
  function automatic logic answer_pays(packet_t p);
    return !goes_away(p) || !is_completion(opcode(p)) || credit_return(p);
  endfunction

  // Only packets for the Adapter of the remote
  function automatic logic [KINDS-1:0] kind(packet_t p);
    return dstid(p) == ID_REMOTE_ADAPTER ? any_kind(p) : '0;
  endfunction

endpackage

// Each queue holds one class of packets, so their length is known, and also
// which packets can be ahead of others
module queue_opcodes_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int SLOTS = 32,

  // Messages, completions and requests. A queue with 0 is never used.
  parameter logic [2:0] HOLDS = 3'b111,

  // This queue has none of the messages between the Adapters
  parameter bit NO_LINK_MESSAGES = 1'b0,

  // No packet in it returns a credit to the remote
  parameter bit NO_CREDITS = 1'b0,

  // All packets in it are for this die
  parameter bit STAYS_HERE = 1'b0,

  // Every completion for the remote returns its credit
  parameter bit ANSWERS_PAY = 1'b0,
  localparam int SLOT_WIDTH = $clog2(SLOTS)
) (
  input logic clk,
  input logic rst,
  input logic [SLOT_WIDTH-1:0] queue_in,
  input logic [SLOT_WIDTH-1:0] queue_out,
  input logic maybe_full,
  input logic puts,
  input packet_t put_packet,
  input packet_t memory [SLOTS]
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire full = queue_in == queue_out && maybe_full;
  wire [SLOT_WIDTH:0] count = {full, SLOT_WIDTH'(queue_in - queue_out)};
  function automatic logic belongs(logic [4:0] op);
    return |(HOLDS & {is_message(op), is_completion(op), is_access(op)});
  endfunction
  logic [SLOTS-1:0] known, no_link_message;
  always_comb begin
    for (int i = 0; i < SLOTS; i++) begin
      known[i] = belongs(opcode(memory[i]));
      no_link_message[i] = any_kind(memory[i]) == '0;
      if ({1'b0, SLOT_WIDTH'(i - queue_out)} >= count) begin
        {known[i], no_link_message[i]} = '1;
      end
    end
  end

  assert_adapter_inside_inv_put_known: assert property (
      puts |-> belongs(opcode(put_packet))
  );
  always_comb if (!rst) assert_adapter_inside_inv_queue_known: assert (&known);
  if (NO_LINK_MESSAGES) begin : g_other
    assert_adapter_inside_inv_put_no_link: assert property (
        puts |-> any_kind(put_packet) == '0
    );
    always_comb begin
      if (!rst) begin

        assert_adapter_inside_inv_no_link_messages: assert (&no_link_message);
    end
    end
  end
  if (NO_CREDITS) begin : g_no_credits
    logic [SLOTS-1:0] none;
    always_comb begin
      for (int i = 0; i < SLOTS; i++) begin
        none[i] = !gives_back(memory[i]) ||
          {1'b0, SLOT_WIDTH'(i - queue_out)} >= count;
      end
    end

    assert_adapter_inside_inv_put_no_credit: assert property (
        puts |-> !gives_back(put_packet)
    );
    always_comb if (!rst) assert_adapter_inside_inv_no_credits: assert (&none);
  end
  if (STAYS_HERE) begin : g_here
    logic [SLOTS-1:0] here;
    always_comb begin
      for (int i = 0; i < SLOTS; i++) begin
        here[i] = !goes_away(memory[i]) ||
          {1'b0, SLOT_WIDTH'(i - queue_out)} >= count;
      end
    end

    assert_adapter_inside_inv_put_here: assert property (
      puts |-> !goes_away(put_packet));
    always_comb if (!rst) assert_adapter_inside_inv_no_away: assert (&here);
  end
  if (ANSWERS_PAY) begin : g_pay
    logic [SLOTS-1:0] pays;
    always_comb begin
      for (int i = 0; i < SLOTS; i++) begin
        pays[i] = answer_pays(memory[i]) ||
          {1'b0, SLOT_WIDTH'(i - queue_out)} >= count;
      end
    end

    assert_adapter_inside_inv_put_pays: assert property (
      puts |-> answer_pays(put_packet));
    always_comb if (!rst) assert_adapter_inside_inv_queue_pays: assert (&pays);
  end

endmodule

// The two packets of the shared buffer. The lowest bit of a slot is 1 for a
// packet from FDI.
module shared_buffer_inv
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic slot_in,
  input logic puts,
  input packet_t put_packet,
  input logic [$bits(packet_t):0] memory [2],
  output packet_t packets [2],
  output logic [1:0] from_rdi
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assign packets[0] = memory[0][$bits(packet_t):1];
  assign packets[1] = memory[1][$bits(packet_t):1];
  assign from_rdi = {!memory[1][0], !memory[0][0]};

  assert_adapter_inside_inv_shared_packet: assert property (
      puts |=> packets[$past(slot_in)] == $past(put_packet)
  );

endmodule

// Queue of the messages between the two Adapters. It holds at most one of
// each kind, counted from the clock in which it is queued until the sender is
// notified that it has left.
module message_queue_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int SLOTS = 32,
  localparam int SLOT_WIDTH = $clog2(SLOTS)
) (
  input logic clk,
  input logic rst,

  // While it is low all waiting messages are dropped, but a message that has
  // started continues
  input logic inband_pres,

  // RDI is in Active or Retrain, in Active, and in LinkError
  input logic rdi_up,
  input logic rdi_active,
  input logic rdi_in_error,

  // FDI is in LinkReset or further down
  input logic fdi_down,

  // Sender cancels the first message in the queue
  input logic drops,

  // Header of the first message in the queue, as the sender receives it
  input logic next_valid,
  input logic [63:0] next_header,

  // Flags of the sender, one for each kind
  input logic [KINDS-1:0] flags,
  input logic sends,
  input packet_t send_packet,
  input logic ready,

  // Message that may have to wait before it enters the queue
  input logic buffer_empty,
  input packet_t buffer_packet,

  // Message that is being sent, and the two cycles until the sender is
  // notified
  input logic out_busy,
  input logic [1:0] out_beat,
  input packet_t out_packet,
  input logic [2:1] left,
  input packet_t [2:1] left_packet,
  input logic [SLOT_WIDTH-1:0] queue_in,
  input logic [SLOT_WIDTH-1:0] queue_out,
  input logic maybe_full,
  input logic puts,
  input packet_t put_packet,
  input logic takes,
  input packet_t memory [SLOTS]
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Queue, the buffer, the serializer and the two cycles after it
  localparam int PLACES = 5;
  wire full = queue_in == queue_out && maybe_full;
  wire [SLOT_WIDTH:0] count = {full, SLOT_WIDTH'(queue_in - queue_out)};
  logic [SLOTS-1:0][KINDS-1:0] in_slot;
  logic [KINDS-1:0][PLACES-1:0] places;
  wire [KINDS-1:0] send_kind = sends ? kind(send_packet) : '0;
  wire [KINDS-1:0] buffer_kind = buffer_empty ? '0 : kind(buffer_packet);
  wire [KINDS-1:0] out_kind = out_busy ? kind(out_packet) : '0;
  wire [KINDS-1:0] out_any = out_busy ? any_kind(out_packet) : '0;
  wire [KINDS-1:0] left_any_1 = left[1] ? any_kind(left_packet[1]) : '0;
  wire [KINDS-1:0] left_any_2 = left[2] ? any_kind(left_packet[2]) : '0;
  wire [KINDS-1:0] left_kind_1 = left[1] ? kind(left_packet[1]) : '0;
  wire [KINDS-1:0] left_kind_2 = left[2] ? kind(left_packet[2]) : '0;

  // Slots in use, stored separately from the pointers, as a step changes
  // only two of them
  logic [SLOTS-1:0] filled;
  wire [SLOTS-1:0] put_slot = puts ? SLOTS'(1) << queue_in : '0;
  wire [SLOTS-1:0] take_slot = takes ? SLOTS'(1) << queue_out : '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) filled <= '0;
    else if (!inband_pres) filled <= '0;
    else filled <= (filled | put_slot) & ~take_slot;
  end
  logic [SLOTS-1:0] filled_right;
  for (genvar i = 0; i < SLOTS; i++) begin : g_filled
    assign filled_right[i] = filled[i] ==
      ({1'b0, SLOT_WIDTH'(i - queue_out)} < count);

    assert_adapter_inside_inv_filled_stays: assert property (
        &filled_right |=> filled_right[i]
    );
  end
  always_comb if (!rst) assert_adapter_inside_inv_filled_right: assert (
      &filled_right);

  // Kinds in the queue and their slots, so that a step of the queue changes
  // only one slot and one kind
  logic [KINDS-1:0] queued;
  logic [KINDS-1:0][SLOT_WIDTH-1:0] at_slot;
  wire [KINDS-1:0] put_kind = puts ? kind(put_packet) : '0;
  wire [KINDS-1:0] take_kind = takes ? kind(memory[queue_out]) : '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {queued, at_slot} <= '0;
    end else begin
      queued <= inband_pres ? (queued | put_kind) & ~take_kind : '0;
      for (int k = 0; k < KINDS; k++) begin
        if (put_kind[k]) at_slot[k] <= queue_in;
      end
    end
  end
  logic [SLOTS-1:0] slots_right;
  always_comb begin
    for (int i = 0; i < SLOTS; i++) begin
      in_slot[i] = filled[i] ? kind(memory[i]) : '0;
      slots_right[i] = filled[i] == (in_slot[i] != '0);
      for (int k = 0; k < KINDS; k++) begin
        slots_right[i] &= in_slot[i][k] ==
          (queued[k] && at_slot[k] == SLOT_WIDTH'(i));
      end
    end
    for (int k = 0; k < KINDS; k++) begin
      places[k] = {queued[k], buffer_kind[k], out_kind[k], left_kind_1[k],
        left_kind_2[k]};
    end
  end

  // Changes in one cycle, relative to the values of the cycle before
  wire out_first = out_busy && out_beat == '0;
  logic [KINDS-1:0] flags_q, send_kind_q, sent_q, left_any_q, left_kind_q,
    head_kind_q, drop_kind_q;
  logic [SLOT_WIDTH-1:0] queue_out_q;
  logic out_first_q, had_one_q, dropped_q;
  packet_t out_packet_q;

  // Nothing was dropped if `pl_inband_pres` was high in the last cycle, and all
  // messages that had started have been sent once it has been low for this long
  localparam int MESSAGE_WORDS = 4, LEAVES = MESSAGE_WORDS + 3;
  localparam int LOW_WIDTH = $clog2(LEAVES + 1);
  logic [LOW_WIDTH-1:0] low_for;
  wire was_up = low_for == '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {flags_q, send_kind_q, sent_q, left_any_q, left_kind_q} <= '0;
      {head_kind_q, queue_out_q, out_first_q, out_packet_q} <= '0;
      {had_one_q, dropped_q, drop_kind_q} <= '0;
      low_for <= LOW_WIDTH'(LEAVES);
    end else begin
      if (inband_pres) low_for <= '0;
      else if (low_for != LOW_WIDTH'(LEAVES)) low_for <= low_for + 1'b1;
      flags_q <= flags;
      send_kind_q <= send_kind;
      sent_q <= ready ? send_kind : '0;
      left_any_q <= left_any_2;
      left_kind_q <= left_kind_2;
      head_kind_q <= kind(memory[queue_out]);
      queue_out_q <= queue_out;
      out_first_q <= out_first;
      had_one_q <= count != '0;
      dropped_q <= drops;
      drop_kind_q <= drops ? any_kind(memory[queue_out]) : '0;
      out_packet_q <= out_packet;
    end
  end

  // `pl_inband_pres` that rises in LinkError is no new Link. It falls again
  // before RDI leaves LinkError, and nothing is sent until then.
  logic false_link_q;
  wire false_link = inband_pres && (false_link_q || !was_up && rdi_in_error);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) false_link_q <= 1'b0;
    else false_link_q <= false_link;
  end

  assert_adapter_inside_inv_false_link_ends: assert property (
    false_link |-> rdi_in_error);

  // All messages of the old Link are therefore sent before the next one starts
  assert_adapter_inside_inv_low_long: assert property (
      inband_pres && !was_up |-> low_for == LOW_WIDTH'(LEAVES) || rdi_in_error
  );

  // Message that is sent while `pl_inband_pres` is low is dropped, but its
  // flag stays high if the next Link starts a cycle later, and that kind would
  // then be blocked forever
  assert_adapter_inside_inv_none_sent_low: assert property (
      inband_pres && !was_up |-> sent_q == '0 || rdi_in_error
  );

  assert_adapter_inside_inv_sends_up: assert property (sends |-> rdi_up);

  assert_adapter_inside_inv_send_kind: assert property (
    sends |-> $onehot(send_kind));

  assert_adapter_inside_inv_flag_free: assert property (
    (send_kind & flags) == '0);

  // Only a message for Active is canceled, and all others stay in the queue
  wire [KINDS-1:0] head_any = any_kind(memory[queue_out]);
  wire [KINDS-1:0] head_kind = kind(memory[queue_out]);

  assert_adapter_inside_inv_next_true: assert property (
      next_valid |-> count != '0 && next_header == memory[queue_out][63:0]
  );

  assert_adapter_inside_inv_drop_next: assert property (
      drops |-> next_valid && takes &&
        (any_kind(packet_t'(next_header)) & ACTIVE_KINDS) != '0
  );

  assert_adapter_inside_inv_drop_active: assert property (
      drops |-> count != '0 && takes && head_any != '0 &&
        (head_any & ~ACTIVE_KINDS) == '0
  );

  // RDI has left Active since the message was created, or FDI goes down. RDI
  // may be back in Active when the message becomes the first in the queue.
  logic [KINDS-1:0] old_q;
  wire [KINDS-1:0] old = rdi_active ? old_q : '1;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) old_q <= '0;
    else old_q <= old & ~(ready ? send_kind : '0);
  end

  assert_adapter_inside_inv_drop_stale: assert property (
      drops |-> (kind(memory[queue_out]) & ~old) == '0 || fdi_down
  );
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_flag_rises: assert ((flags & ~flags_q &
          ~sent_q) == '0);
  end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_flag_set: assert ((sent_q & ~flags) == '0);
  end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_flag_falls: assert (!was_up ||
        (flags_q & ~flags & ~left_any_q & ~drop_kind_q) == '0);
  end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_flag_cleared: assert (
        (left_kind_q & ~send_kind_q & flags) == '0);
  end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_flag_taken_back: assert ((drop_kind_q &
          flags) == '0);
  end
  end

  // Drop clears all flags except one that was raised in that cycle
  always_comb begin
    if (!rst && !was_up) begin

      assert_adapter_inside_inv_flag_dropped: assert ((flags & ~sent_q) == '0);
  end
  end
  always_comb begin
    if (!rst && was_up && queue_out != queue_out_q && !dropped_q) begin

      assert_adapter_inside_inv_take: assert (out_first &&
          out_kind == head_kind_q);
  end
  end
  always_comb begin
    if (!rst && queue_out == queue_out_q && out_first && !out_first_q) begin

      assert_adapter_inside_inv_other_out: assert (out_any == '0);
  end
  end

  // Message that starts was the first in the queue, also in the cycle of a
  // drop
  always_comb begin
    if (!rst && out_first && !out_first_q && out_any != '0) begin

      assert_adapter_inside_inv_start_known: assert (low_for <= LOW_WIDTH'(1) &&
          had_one_q &&
        out_kind == head_kind_q);
  end
  end
  always_comb begin
    if (!rst && out_busy && !out_first) begin

      assert_adapter_inside_inv_out_steady: assert (out_packet == out_packet_q);
  end
  end

  // Facts that follow from the ones above. A message that is dropped at once
  // still raises its flag for a cycle.
  wire [KINDS-1:0] true_flags = was_up ? flags : flags & ~sent_q;
  wire none_waits = queued == '0 && buffer_kind == '0;

  // No message starts while it is low, so a message that is still being sent
  // has progressed at least this far
  wire far_enough =
    (out_kind == '0 || low_for <= LOW_WIDTH'(out_beat) + 1'b1) &&
    (left_kind_1 == '0 || low_for <= LOW_WIDTH'(MESSAGE_WORDS + 1)) &&
    (left_kind_2 == '0 || low_for <= LOW_WIDTH'(MESSAGE_WORDS + 2));

  // One part for each kind and each slot, and then those for all. A step is
  // proven for one part at a time.
  localparam int PARTS = KINDS + 5 + SLOTS;
  logic [PARTS-1:0] right;
  always_comb begin
    for (int k = 0; k < KINDS; k++) begin
      right[k] = $onehot0(places[k]) && (false_link_q || (places[k] != '0 ?
        true_flags[k] || !was_up : !true_flags[k]));
    end
    right[KINDS] = count == $countones(queued);
    right[KINDS+1] = was_up && !false_link_q || none_waits;
    right[KINDS+2] = far_enough;

    // Buffer holds one of these messages or no message at all
    right[KINDS+3] = buffer_empty || buffer_kind != '0 ||
      !is_message(opcode(buffer_packet));
    right[KINDS+4] = {out_any, left_any_1, left_any_2} ==
      {out_kind, left_kind_1, left_kind_2};
    right[PARTS-1:KINDS+5] = slots_right;
  end
  wire all_right = &right;
  always_comb if (!rst) assert_adapter_inside_inv_queue_right: assert (
      all_right);

  // Sender waits only while its message is in one of the places. A flag
  // that a false Link kept high ends with that Link, so it blocks no later
  // message.
  logic [KINDS-1:0] word_pending, not_out;
  always_comb begin
    for (int k = 0; k < KINDS; k++) begin
      word_pending[k] = places[k] != '0;
      not_out[k] = queued[k] || buffer_kind[k];
    end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_awaited_true: assert (
        false_link_q || (true_flags & ~word_pending) == '0);
  end
  end

  // Queue therefore always has space for one more
  always_comb if (!rst) assert_adapter_inside_inv_room: assert (!full);

endmodule

// The most clocks that a message may wait. Only clocks count in which RDI is up
// and the Physical Layer allows `lp_cfg` to send. The first in the queue is
// sent within a few of them, and at most one of each other kind is ahead of any
// other.
module message_wait_inv
  import link_message_pkg::*;
#(
  // Two packets of four words, the one that is being sent and one more that was
  // selected before, and the clocks to load each
  parameter int HEAD_WITHIN = 10,
  parameter int SLOT_WIDTH = 5
) (
  input logic clk,
  input logic rst,
  input logic inband_pres,
  input logic moves,
  input logic takes,
  input logic any_queued,
  input logic [KINDS-1:0] queued,
  input logic [KINDS-1:0] in_buffer,
  input logic [KINDS-1:0][SLOT_WIDTH-1:0] at_slot,
  input logic [SLOT_WIDTH-1:0] queue_out,

  // In the serializer, with no word sent yet
  input logic [KINDS-1:0] at_first,

  // Queued and not started yet, and the ones that start
  input logic [KINDS-1:0] owes,
  input logic [KINDS-1:0] started,
  input logic [KINDS-1:0] dropped
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int EACH = HEAD_WITHIN + 1, MOST = EACH * KINDS;
  localparam int WIDTH = $clog2(MOST + 2), KIND_WIDTH = $clog2(KINDS + 1);
  localparam int IN_BUFFER = 2;
  logic [WIDTH-1:0] head_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) head_for <= '0;
    else if (!inband_pres || !any_queued || takes) head_for <= '0;
    else if (moves && head_for != '1) head_for <= head_for + 1'b1;
  end

  assert_adapter_inside_inv_head_moves: assert property (
    head_for <= WIDTH'(HEAD_WITHIN));

  cover_adapter_inside_inv_head_late: cover property (
    head_for == WIDTH'(HEAD_WITHIN));

  // The most clocks for this many messages. It is a sum because the tool leaves
  // the result of a multiplication undriven.
  function automatic logic [WIDTH-1:0] clocks_of(logic [KIND_WIDTH-1:0] n);
    clocks_of = '0;
    for (int i = 0; i < KINDS; i++) begin
      if (i < n) clocks_of += WIDTH'(EACH);
    end
  endfunction

  for (genvar k = 0; k < KINDS; k++) begin : g_kind
    logic [WIDTH-1:0] waited;
    logic [KIND_WIDTH-1:0] served;
    logic [1:0] buffered;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        {waited, served, buffered} <= '0;
      end else begin
        buffered <= !in_buffer[k] ? '0 : buffered + 2'(buffered != '1);
        if (!queued[k]) begin
          {waited, served} <= '0;
        end else begin
          if (moves && waited != '1) waited <= waited + 1'b1;
          if (takes) served <= served + 1'b1;
        end
      end
    end

    // One bit wider than either needs, so that the sum can't wrap
    wire [SLOT_WIDTH:0] ahead = {1'b0, SLOT_WIDTH'(at_slot[k] - queue_out)};

    // Number served, including those that were ahead when it arrived
    assert_adapter_inside_inv_ahead: assert property (
        queued[k] |-> served + ahead < (SLOT_WIDTH + 1)'(KINDS)
    );

    assert_adapter_inside_inv_waited: assert property (
        queued[k] |-> waited <= clocks_of(served) + head_for
    );

    assert_adapter_inside_inv_in_buffer: assert property (
        in_buffer[k] |-> buffered < 2'(IN_BUFFER)
    );

    // The most clocks that a message may wait, which also proves that it is
    // sent
    assert_adapter_inside_inv_out_in_time: assert property (
        queued[k] |-> waited < WIDTH'(MOST)
    );

    // Same from the clock in which it was queued. The message is in the
    // buffer, in the queue or at its first word, which waits for no other
    // packet.
    logic [WIDTH-1:0] owed_for;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) owed_for <= '0;
      else if (!owes[k] || started[k] || dropped[k] || !inband_pres) begin
        owed_for <= '0;
      end else if (moves && owed_for != '1) owed_for <= owed_for + 1'b1;
    end

    assert_adapter_inside_inv_first_starts: assert property (
        at_first[k] && moves |-> started[k]
    );

    assert_adapter_inside_inv_pending_where: assert property (
        owes[k] && inband_pres |-> in_buffer[k] || queued[k] || at_first[k]
    );

    assert_adapter_inside_inv_pending_so_far: assert property (
        owes[k] && inband_pres |-> owed_for <= (in_buffer[k] ?
          WIDTH'(buffered) : queued[k] ? waited + WIDTH'(IN_BUFFER) :
          WIDTH'(MOST + IN_BUFFER))
    );

    assert_adapter_inside_inv_pending_in_time: assert property (
        owes[k] && inband_pres |-> owed_for <= WIDTH'(MOST + IN_BUFFER)
    );
  end

endmodule

// Rate at which messages leave the queue. The first in the queue may have
// two other packets ahead of it, and the later ones follow directly after each
// other.
module message_pace_inv
  import link_message_pkg::*;
#(
  parameter int FIRST_WITHIN = 10,
  parameter int NEXT_WITHIN = 2,
  parameter int WAIT_WIDTH = 8,
  parameter int SERVED_WIDTH = 4
) (
  input logic clk,
  input logic rst,
  input logic inband_pres,
  input logic takes,
  input logic any_queued,
  input logic [KINDS-1:0] queued,
  input logic [WAIT_WIDTH-1:0] head_for,
  input logic [KINDS-1:0][WAIT_WIDTH-1:0] waited,
  input logic [KINDS-1:0][SERVED_WIDTH-1:0] served,
  output logic follows
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Message has left the queue, and the queue hasn't been empty since
  always_ff @(posedge clk or posedge rst) begin
    if (rst) follows <= 1'b0;
    else if (!inband_pres) follows <= 1'b0;
    else if (takes) follows <= 1'b1;
    else if (!any_queued) follows <= 1'b0;
  end

  // It is a sum because the tool leaves the result of a multiplication undriven
  function automatic logic [WAIT_WIDTH-1:0] clocks_of(
      logic [SERVED_WIDTH-1:0] n);
    clocks_of = '0;
    for (int i = 0; i < KINDS; i++) begin
      if (i < n) begin
        clocks_of += WAIT_WIDTH'(1 + (i == 0 ? FIRST_WITHIN : NEXT_WITHIN));
      end
    end
  endfunction
  for (genvar k = 0; k < KINDS; k++) begin : g_kind
    assert_adapter_inside_inv_served_follows: assert property (
        queued[k] && served[k] != '0 |-> follows
    );

    assert_adapter_inside_inv_pace: assert property (
        queued[k] |-> waited[k] <= clocks_of(served[k]) + head_for
    );
  end

endmodule

// Message to the other Adapter belongs to the Link in which it was created.
// Waiting messages are dropped while `pl_inband_pres` is low, so no old one
// starts in the next Link, and none is lost while it stays high.
module link_messages_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic inband_pres,

  // Link state machines queue a message
  input logic sends,
  input logic ready,
  input packet_t send_packet,

  // Message starts on `lp_cfg`
  input logic starts,
  input packet_t start_packet,

  // Message is in the buffer or the queue, and hasn't started
  input logic [KINDS-1:0] waiting,

  // Canceled when it was first in the queue, which is possible only for a
  // message for Active
  input logic [KINDS-1:0] dropped,
  output logic [KINDS-1:0] owes,
  output logic [KINDS-1:0] started
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire [KINDS-1:0] offered = sends && ready ? kind(send_packet) : '0;
  assign started = starts ? kind(start_packet) : '0;
  logic inband_pres_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) inband_pres_q <= 1'b0;
    else inband_pres_q <= inband_pres;
  end
  wire next_link = inband_pres && !inband_pres_q;
  for (genvar k = 0; k < KINDS; k++) begin : g_kind
    // Queued since the last rise of `pl_inband_pres` and not sent yet, and the
    // same with `pl_inband_pres` high ever since
    logic made_q, owed;
    wire made = made_q && !next_link;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        {made_q, owed} <= '0;
      end else begin
        made_q <= offered[k] || made && !started[k];
        owed <= inband_pres && (offered[k] ||
          owed && !started[k] && !dropped[k]);
      end
    end
    always_comb begin
      if (!rst) begin

        assert_adapter_inside_inv_waiting_new: assert (!waiting[k] || made);
    end
    end

    assert_adapter_inside_inv_started_new: assert property (
      started[k] |-> made);
    assign owes[k] = owed;

    cover_adapter_inside_inv_dropped: cover property (
        owed && !inband_pres ##[1:$] next_link ##[1:$] offered[k]
    );
  end

endmodule

// Credit of a message is returned once the message has left its queue, and
// that of a request once the registers have accepted it. The bus doesn't
// distinguish the two, so this module follows the packets from the port through
// the queues.
module received_messages_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int SLOTS = 32,
  parameter int CREDITS = 32,
  localparam int SLOT_WIDTH = $clog2(SLOTS),
  localparam int COUNT_WIDTH = $clog2(CREDITS + 1)
) (
  input logic clk,
  input logic rst,

  // First phase of a message on the port, and the last one of any packet
  input logic message,
  input logic done,
  input packet_t packet,
  input logic credit_return,

  // First phase of a request, and the events of the requests that the
  // remote receives
  input logic link_starts,
  input logic request_starts,
  input logic completion_starts,
  input logic request_completed,

  // Request waits for the register side, which doesn't accept it
  input logic request_waits,

  // RDI has acknowledged the wake request, so a credit can be sent
  input logic awake,

  // Number of words of the packet on the port that have arrived
  input logic [1:0] word,

  // Packet has arrived in part, and the credits left at the port
  input logic packet_in_progress,
  input logic [4:0] under_way_opcode,
  input logic [COUNT_WIDTH-1:0] port_credits,

  // End of the packet inside the block a cycle later, good or not
  input logic taken_in,
  input logic [4:0] taken_opcode,

  // Receive queues, for messages, completions and requests, and the last
  // one unused
  input logic [3:0] puts,
  input packet_t put_packet,
  input logic [3:0] takes,
  input logic [3:0][SLOT_WIDTH-1:0] queue_in,
  input logic [3:0][SLOT_WIDTH-1:0] queue_out,
  input logic [3:0] maybe_full,

  // Content of the first three
  input packet_t held [3][SLOTS],

  // Counts of the block, for credits to return and for waiting requests
  input logic [COUNT_WIDTH-1:0] pending,
  input logic [COUNT_WIDTH-1:0] queued_requests,

  // Credits due in this cycle, the new ones among them, and the part of
  // these from requests that are cleared out of their queue
  input logic [COUNT_WIDTH:0] due,
  input logic [COUNT_WIDTH:0] new_due,
  input logic [COUNT_WIDTH:0] cleared
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Bad header may have any opcode, and every packet except a completion uses
  // a credit
  function automatic logic is_request_kind(logic [4:0] op);
    return !is_message(op) && !is_completion(op);
  endfunction

  // Adapter accepts all of them itself, whatever their destination is, so
  // none waits for FDI
  assert_adapter_inside_inv_messages_first: assert property (
      puts[0] |-> is_message(opcode(put_packet))
  );

  assert_adapter_inside_inv_completions_second: assert property (
      puts[1] |-> is_completion(opcode(put_packet))
  );

  assert_adapter_inside_inv_requests_third: assert property (
      puts[2] |-> is_access(opcode(put_packet))
  );
  always_comb if (!rst) assert_adapter_inside_inv_last_unused: assert (
      !puts[3]);

  logic [3:0][SLOT_WIDTH:0] count;
  always_comb begin
    for (int i = 0; i < 4; i++) begin
      count[i] = {queue_in[i] == queue_out[i] && maybe_full[i],
                  SLOT_WIDTH'(queue_in[i] - queue_out[i])};
    end
  end
  logic [2:0] held_right;
  always_comb begin
    held_right = '1;
    for (int q = 0; q < 3; q++) begin
      for (int i = 0; i < SLOTS; i++) begin
        if ({1'b0, SLOT_WIDTH'(i - queue_out[q])} < count[q]) begin
          unique case (q)
            0: held_right[q] &= is_message(opcode(held[q][i]));
            1: held_right[q] &= is_completion(opcode(held[q][i]));
            default: held_right[q] &= is_access(opcode(held[q][i]));
          endcase
        end
      end
    end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_held_right: assert (&held_right &&
          count[3] == '0);
  end
  end

  // Messages and requests in their queues now, and in the next cycle unless
  // the queue is cleared
  typedef logic [1:0][COUNT_WIDTH-1:0] counts_t;
  counts_t queued, waiting;
  always_comb begin
    for (int k = 0; k < 2; k++) begin
      queued[k] = count[2*k];
      waiting[k] = queued[k] + COUNT_WIDTH'(puts[2*k]) -
        COUNT_WIDTH'(takes[2*k]);
    end
  end

  // Packets that have arrived completely and whose credit wasn't returned yet.
  // While the credit of a request that has left its queue is due, a returned
  // credit counts for that one, so each request has its credit back long before
  // its answer.
  counts_t unpaid;
  wire message_left = unpaid[0] != waiting[0];
  wire request_left = unpaid[1] != waiting[1];

  // If neither has left, the queue of the requests is being cleared
  wire credit_for_message = !request_left &&
    (message_left || unpaid[1] == '0);
  wire [1:0] arrives = {2{done}} &
    {is_request_kind(opcode(packet)), is_message(opcode(packet))};
  wire [1:0] paid = {2{credit_return}} &
    {!credit_for_message, credit_for_message};
  logic [1:0] arrived;
  logic done_q;

  // Bad request isn't forwarded, so the remote never gets an answer
  logic arrived_request;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      arrived_request <= 1'b0;
    end else begin
      arrived_request <= done && parity_good(packet) &&
        is_access(opcode(packet));
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {unpaid, arrived, done_q} <= '0;
    end else begin
      for (int k = 0; k < 2; k++) begin
        unpaid[k] <= unpaid[k] + COUNT_WIDTH'(arrives[k]) -
          COUNT_WIDTH'(paid[k]);
      end
      arrived <= arrives;
      done_q <= done;
    end
  end
  always_comb if (!rst) assert_adapter_inside_inv_taken_when: assert (
      taken_in == done_q);

  // Request enters its queue in the cycle after a good one has arrived, and
  // at no other time
  always_comb begin
    if (!rst && puts[2]) begin

      assert_adapter_inside_inv_taken_request: assert (arrived_request);
  end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_taken_kind: assert (arrived == ({2{done_q}} &
        {is_request_kind(taken_opcode), is_message(taken_opcode)}));
  end
  end

  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_unpaid_total: assert (unpaid[0] + unpaid[1] +
          port_credits +
        COUNT_WIDTH'(packet_in_progress &&
            !is_completion(under_way_opcode)) == CREDITS);
  end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_unpaid_same: assert (u_credit.credits_pending ==
          unpaid[0] +
        COUNT_WIDTH'(packet_in_progress && is_message(under_way_opcode)));
  end
  end

  // Block owes one credit for each packet that has left, whether accepted,
  // cleared or dropped
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_requests_queued: assert (queued_requests ==
          queued[1]);
  end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_credits_pending: assert (pending + queued[0] +
          queued[1] +
        (arrived != '0) == unpaid[0] + unpaid[1]);
  end
  end
  for (genvar k = 0; k < 2; k++) begin : g_kind
    always_comb begin
      if (!rst) begin

        assert_adapter_inside_inv_unpaid_most: assert (
          queued[k] + COUNT_WIDTH'(arrived[k]) <= unpaid[k]);
    end
    end

    assert_adapter_inside_inv_pending_there: assert property (
      paid[k] |-> unpaid[k] != '0);
  end

  // Credit is returned only if one is due. Due are all packets that have
  // arrived and don't wait in a queue, and all requests if they are cleared.
  wire clears = cleared != '0;

  assert_adapter_inside_inv_due_pulse: assert property (
    credit_return |-> due != '0);

  assert_adapter_inside_inv_due_waiting: assert property (
      waiting[0] <= unpaid[0] && waiting[1] <= unpaid[1]
  );

  assert_adapter_inside_inv_due_new: assert property (
      new_due == (clears ? cleared : takes[2]) + takes[0] +
        (arrived != '0 && !puts[0] && !puts[2])
  );

  assert_adapter_inside_inv_due_cleared: assert property (
      clears |-> cleared == queued[1] && !puts[2]
  );

  assert_adapter_inside_inv_due_total: assert property (
      due + waiting[0] + (clears ? '0 : waiting[1]) == unpaid[0] + unpaid[1]
  );

  // Message continues whatever the register side does, which may never accept
  // a request or answer one. RDI only has to acknowledge wake requests and
  // return its credits.
  assert_adapter_inside_inv_credit_comes: assert property (
      unpaid[0] != '0 |-> s_eventually paid[0]
  );

  cover_adapter_inside_inv_past_waiting_request: cover property (
      request_waits throughout (paid[0] ##[1:$] paid[0])
  );

  // Physical Layer waits for these credits and depends on the bound
  message_credit_props #(.ADAPTER_IS_DUT(1'b1), .CREDITS(CREDITS))
    u_credit (.clk, .rst, .message, .credit_return, .credit_for_message);

  // Physical Layer also requires that the credit of a request is back
  // before its answer is sent
  answer_credit_props #(.ADAPTER_IS_DUT(1'b1), .CREDITS(CREDITS))
    u_answer (.clk, .rst, .link_starts, .request_starts, .credit_return,
              .credit_for_message, .completion_starts, .request_completed);

  // Reasons for the bound. The wake stays, a message leaves its queue at
  // once, and one credit is returned per cycle while any packet that has left
  // is without its credit.
  localparam int WAKE_MOST = 6;

  assert_adapter_inside_inv_quick_wake: assert property (awake |=> awake);

  assert_adapter_inside_inv_quick_wake_soon: assert property (
    1'b1 |-> ##[0:WAKE_MOST] awake);

  assert_adapter_inside_inv_quick_taken: assert property (
      count[0] != '0 |-> ##[0:1] takes[0]
  );

  assert_adapter_inside_inv_quick_few: assert property (count[0] <= 2);

  assert_adapter_inside_inv_quick_pays: assert property (
      awake && (message_left || request_left) |-> credit_return
  );

  assert_adapter_inside_inv_quick_word: assert property (
      unpaid[0] == '0 && u_credit.credits_pending != '0 |->
          u_credit.cycles_since_credit < word
  );

  // Packet takes at least two cycles to arrive, and its credit takes one. The
  // load is two for each packet without its credit and one for the packet that
  // is arriving. It therefore grows by at most one per cycle, and falls while
  // any packet has left.
  localparam int LOAD_MOST = 16, LOAD_WIDTH = COUNT_WIDTH + 2;
  wire [LOAD_WIDTH-1:0] load =
    LOAD_WIDTH'({unpaid[0] + unpaid[1], 1'b0}) +
    LOAD_WIDTH'(packet_in_progress && !is_completion(under_way_opcode));
  logic [LOAD_WIDTH-1:0] asleep_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) asleep_for <= '0;
    else if (!awake) asleep_for <= asleep_for + 1'b1;
  end

  assert_adapter_inside_inv_quick_asleep: assert property (
      !awake |-> asleep_for <= LOAD_WIDTH'(WAKE_MOST)
  );

  assert_adapter_inside_inv_quick_asleep_load: assert property (
      !awake |-> load <= asleep_for
  );

  assert_adapter_inside_inv_quick_load: assert property (
    load <= LOAD_WIDTH'(LOAD_MOST));

  // Oldest message without its credit is on the port or in its queue for a
  // few cycles, and from then on the load falls until its credit is returned
  localparam int IN_MOST = 8, WAIT_MOST = 28;
  wire message_out = unpaid[0] != queued[0] + COUNT_WIDTH'(arrived[0]);

  assert_adapter_inside_inv_quick_in: assert property (
      u_credit.credits_pending != '0 && !message_out |->
          u_credit.cycles_since_credit <= IN_MOST
  );

  assert_adapter_inside_inv_quick_age: assert property (
      u_credit.credits_pending != '0 |->
        LOAD_WIDTH'(u_credit.cycles_since_credit) + load <=
            LOAD_WIDTH'(WAIT_MOST)
  );

endmodule

// Packets without their credit, as the rule on RESET counts them, are those
// in the block and the one on the port
module reset_credits_inv #(
  parameter int CREDITS = 32,
  localparam int COUNT_WIDTH = $clog2(CREDITS + 2)
) (
  input logic rst,
  input logic [COUNT_WIDTH-1:0] owed,
  input logic [COUNT_WIDTH-1:0] old,
  input logic [COUNT_WIDTH-1:0] unpaid,
  input logic packet_in_progress
);

  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_back_pending: assert (owed ==
          unpaid + COUNT_WIDTH'(packet_in_progress));
  end
  end
  always_comb if (!rst) assert_adapter_inside_inv_back_stale: assert (old <=
      owed);

endmodule

// Requests of the remote fit in the block, so none delays a message. The
// requests inside and the completions in flight are never more than the
// requests that the remote waits for.
module remote_requests_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int SLOTS = 32,
  localparam int SLOT_WIDTH = $clog2(SLOTS),
  localparam int COUNT_WIDTH = SLOT_WIDTH + 1
) (
  input logic clk,
  input logic rst,
  input logic link_starts,

  // There is no Link and no training, for at least a cycle
  input logic low,

  // In addition no request of the old Link has arrived for a few cycles
  input logic dry,

  // Link has been down for a few cycles, whatever has arrived in them
  input logic long_low,

  // Credits of the remote, and its requests that have no answer
  input logic [COUNT_WIDTH-1:0] credits,
  input logic [COUNT_WIDTH-1:0] unanswered,

  // Behind the port, and in the queue of the requests
  input logic arrived,
  input logic [COUNT_WIDTH-1:0] queued,

  // Buffer in front of the mailbox
  input logic shared_in,
  input logic shared_out,
  input logic shared_maybe_full,
  input packet_t shared_memory [2],
  input logic [1:0] shared_from_rdi,
  input logic [3:0] contexts,

  // Output path, starting with the buffer after the mailbox
  input logic buffer_empty,
  input packet_t buffer_packet,
  input logic [SLOT_WIDTH-1:0] completions_in,
  input logic [SLOT_WIDTH-1:0] completions_out,
  input logic completions_maybe_full,
  input logic out_busy,
  input packet_t out_packet,

  // Changes in this cycle, from the port to the end of the answer. A new
  // request has arrived, one leaves its queue, one leaves the shared buffer,
  // and a completion enters its queue, leaves it and has been sent.
  input logic comes,
  input logic queue_takes,
  input logic shared_takes,
  input logic completions_puts,
  input logic completions_takes,
  input logic out_done
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int CREDITS = 4;

  // Wide enough for the sum of all three
  localparam int SUM_WIDTH = COUNT_WIDTH + 2;

  // Slots in use
  logic [1:0] shared_used;
  always_comb begin
    if (shared_in == shared_out) shared_used = {2{shared_maybe_full}};
    else shared_used = 2'b01 << shared_out;
  end
  wire [SUM_WIDTH-1:0] still_inside = SUM_WIDTH'(arrived) + queued +
    (shared_used[0] && shared_from_rdi[0] &&
      is_access(opcode(shared_memory[0]))) +
    (shared_used[1] && shared_from_rdi[1] &&
      is_access(opcode(shared_memory[1]))) +
    SUM_WIDTH'($countones(contexts));

  wire [COUNT_WIDTH-1:0] completions = {
    completions_in == completions_out && completions_maybe_full,
    SLOT_WIDTH'(completions_in - completions_out)};
  wire [SUM_WIDTH-1:0] word_pending = SUM_WIDTH'(completions) +
    (!buffer_empty && is_completion(opcode(buffer_packet)) &&
      goes_away(buffer_packet)) +
    (out_busy && is_completion(opcode(out_packet)));

  // Each stage passes on what the next one accepts, so the sum can't grow
  // without a new request
  typedef logic [SUM_WIDTH-1:0] sum_t;
  wire [1:0] in_shared = shared_used & shared_from_rdi &
    {is_access(opcode(shared_memory[1])), is_access(opcode(shared_memory[0]))};
  wire leaves_shared = shared_takes && in_shared[shared_out];
  wire in_buffer = !buffer_empty && is_completion(opcode(buffer_packet)) &&
    goes_away(buffer_packet);
  wire in_out = out_busy && is_completion(opcode(out_packet));

  assert_adapter_inside_inv_stage_port: assert property (
    1'b1 |=> arrived == $past(comes));

  assert_adapter_inside_inv_stage_queue: assert property (
      1'b1 |=> sum_t'(queued) + $past(queue_takes) <=
        $past(sum_t'(queued) + arrived)
  );

  assert_adapter_inside_inv_stage_shared: assert property (
      1'b1 |=> sum_t'($countones(in_shared)) + $past(leaves_shared) <=
        $past(sum_t'($countones(in_shared)) + queue_takes)
  );

  assert_adapter_inside_inv_stage_contexts: assert property (
      1'b1 |=> sum_t'($countones(contexts & ~$past(contexts))) <=
        $past(sum_t'(leaves_shared))
  );

  assert_adapter_inside_inv_stage_buffer: assert property (
      1'b1 |=> sum_t'(in_buffer) + $past(completions_puts) <=
        $past(sum_t'(in_buffer)) + $countones($past(contexts) & ~contexts)
  );

  assert_adapter_inside_inv_stage_completions: assert property (
      1'b1 |=> sum_t'(completions) + $past(completions_takes) <=
        $past(sum_t'(completions) + completions_puts)
  );

  assert_adapter_inside_inv_stage_out: assert property (
      1'b1 |=> sum_t'(in_out) + $past(out_done) <=
        $past(sum_t'(in_out) + completions_takes)
  );

  assert_adapter_inside_inv_stage_answered: assert property (
      !link_starts && (unanswered != '0 || !out_done) |=>
        sum_t'(unanswered) + $past(out_done) >=
        $past(sum_t'(unanswered) + comes)
  );

  // Only a completion returns a credit
  always_comb begin
    if (!rst && !buffer_empty && gives_back(buffer_packet)) begin

      assert_adapter_inside_inv_buffer_gives: assert (
          is_completion(opcode(buffer_packet)));
  end
  end
  always_comb begin
    if (!rst && out_busy && gives_back(out_packet)) begin

      assert_adapter_inside_inv_out_gives: assert (
          is_completion(opcode(out_packet)));
  end
  end
  always_comb begin
    if (!rst && out_busy) begin

      assert_adapter_inside_inv_out_pays: assert (answer_pays(out_packet));
  end
  end

  // Without a Link no context is in use, and every request is dropped
  always_comb if (!rst &&
      low) assert_adapter_inside_inv_low_free: assert (contexts == '0);

  // Nothing waits in front of the mailbox then either, and the whole path
  // empties
  assert_adapter_inside_inv_low_takes: assert property (
      low && shared_used != '0 |-> shared_takes
  );
  always_comb begin
    if (!rst && dry) begin
      assert_adapter_inside_inv_dry_queue: assert (!arrived && queued == '0);

      assert_adapter_inside_inv_dry_shared: assert (in_shared == '0);

      assert_adapter_inside_inv_dry_answers: assert (word_pending == '0);
    end
  end

  // Request that still arrives is dropped, so it causes no completion
  always_comb begin
    if (!rst && long_low) begin

      assert_adapter_inside_inv_late_answers: assert (word_pending == '0);
  end
  end
  wire all_right = still_inside + word_pending <= SUM_WIDTH'(unanswered) &&
    unanswered <= CREDITS;

  assert_adapter_inside_inv_rise_empty: assert property (
      link_starts |-> still_inside == '0 && word_pending == '0
  );
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_remote_most: assert (all_right);
  end
  end

  // Each answer returns its credit
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_remote_paid: assert (credits + unanswered >=
          CREDITS);
  end
  end

  // No credit is returned twice, as every request inside still owes its own
  wire has_room = sum_t'(credits) + still_inside + word_pending <= CREDITS;
  always_comb if (!rst) assert_adapter_inside_inv_remote_room: assert (
      has_room);

  cover_adapter_inside_inv_remote_full: cover property (
      $countones(contexts) == CREDITS - 1 && still_inside == CREDITS
  );

endmodule

// Credits of the remote between the port and the mailbox. The checker
// counts one when its packet ends on the port, and the block some cycles later,
// so the difference is the content of the queues between them.
module credit_returns_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int SLOTS = 32,
  localparam int QUEUES = 3,
  localparam int SLOT_WIDTH = $clog2(SLOTS),
  localparam int WIDTH = 10
) (
  input logic clk,
  input logic rst,

  // Last phase of a good packet on the port, which is queued a cycle later
  input logic comes,
  input packet_t packet,
  input logic [QUEUES-1:0] puts,
  input packet_t put_packet,
  input logic [QUEUES-1:0] takes,

  // Requests and completions are dropped as the Link goes down
  input logic [QUEUES-1:0] flushes,
  input logic [QUEUES-1:0][SLOT_WIDTH-1:0] queue_in,
  input logic [QUEUES-1:0][SLOT_WIDTH-1:0] queue_out,
  input logic [QUEUES-1:0] maybe_full,
  input packet_t held [QUEUES][SLOTS],

  // Buffer in front of the mailbox
  input logic shared_in,
  input logic shared_out,
  input logic shared_maybe_full,
  input packet_t shared_memory [2],
  input logic [1:0] shared_from_rdi,

  // Credits that the mailbox adds in this cycle, its count and the count at
  // the pins
  input logic [2:0] block_returns,
  input logic [2:0] block_credits,
  input logic starting,
  input logic [WIDTH-1:0] pin_credits,
  input logic shared_puts,
  input logic shared_takes,
  input logic commits,

  // RDI enters Active, and credits that arrive before that count for the next
  // Link
  input logic fresh,
  input logic early,
  input logic [WIDTH-1:0] pin_early
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // The most credits that one packet returns
  localparam int MOST_AT_ONCE = 4;
  function automatic logic [WIDTH-1:0] worth(packet_t p);
    if (!is_message(opcode(p))) return WIDTH'(credit_return(p));

    // Message for another destination or without a valid source is dropped
    if (is_msg(p, CODE_NOP, '0) && msginfo(p) <= 16'(MOST_AT_ONCE) &&
        dstid(p) == ID_REMOTE_ADAPTER && is_link_source(srcid(p))) begin
      return WIDTH'(msginfo(p));
    end
    return '0;
  endfunction

  // Credits of packets that ended before the count for the next Link began
  // belong to the old Link. The mailbox has to have passed them before it uses
  // a new credit.
  logic early_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) early_q <= 1'b0;
    else early_q <= early;
  end
  wire begins = early && !early_q;
  logic [QUEUES-1:0][SLOT_WIDTH:0] old_queued;
  logic [1:0] old_shared, shared_used;
  always_comb begin
    if (shared_in == shared_out) shared_used = {2{shared_maybe_full}};
    else shared_used = 2'b01 << shared_out;
  end
  wire old_moves = |(takes & {old_queued[2] != '0, old_queued[1] != '0,
                              old_queued[0] != '0});
  wire [1:0] shared_put = {2{shared_puts}} & (2'b01 << shared_in);
  wire [1:0] shared_take = {2{shared_takes}} & (2'b01 << shared_out);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {old_queued, old_shared} <= '0;
    else if (begins) begin
      for (int q = 0; q < QUEUES; q++) begin
        old_queued[q] <= flushes[q] ? '0 :
          {queue_in[q] == queue_out[q] && maybe_full[q],
            SLOT_WIDTH'(queue_in[q] - queue_out[q])} + puts[q] - takes[q];
      end
      old_shared <= (shared_used | shared_put) & ~shared_take;
    end else begin
      for (int q = 0; q < QUEUES; q++) begin
        if (flushes[q]) old_queued[q] <= '0;
        else if (takes[q] && old_queued[q] != '0) begin
          old_queued[q] <= old_queued[q] - 1'b1;
        end
      end
      old_shared <= (old_shared & ~shared_take) | shared_put & {2{old_moves}};
    end
  end
  wire old_left = old_queued != '0 || old_shared != '0;

  // They leave within a few cycles, as the mailbox accepts one packet in every
  // cycle
  localparam int OLD_MOST = 6, SINCE_WIDTH = $clog2(OLD_MOST + 1);
  logic [SINCE_WIDTH-1:0] since;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) since <= SINCE_WIDTH'(OLD_MOST);
    else if (begins) since <= '0;
    else if (since != SINCE_WIDTH'(OLD_MOST)) since <= since + 1'b1;
  end
  always_comb begin
    if (!rst && since == SINCE_WIDTH'(OLD_MOST)) begin

      assert_adapter_inside_inv_stale_short: assert (!old_left);
  end
  end

  // Rate at which they leave. The buffer passes on one packet per cycle and
  // holds at most one, and at most one waits in the queues.
  localparam int OLD_WIDTH = SLOT_WIDTH + 4;
  logic [OLD_WIDTH-1:0] old_waiting, old_count;
  logic old_there;
  always_comb begin
    old_waiting = '0;
    old_there = (old_shared & ~shared_used) == '0;
    for (int q = 0; q < QUEUES; q++) begin
      old_waiting += OLD_WIDTH'(old_queued[q]);
      if (queue_in[q] == queue_out[q] && !maybe_full[q] &&
          old_queued[q] != '0) old_there = 1'b0;
    end
    old_count = old_waiting + OLD_WIDTH'(old_shared[0]) +
      OLD_WIDTH'(old_shared[1]);
  end
  wire old_leaves = shared_used != 2'b11 && old_there && (begins ||
    (since == '0 ? old_waiting <= 1 && old_count <= 2 :
     since == 1 ? old_count <= 1 :
     since == 2 ? old_waiting == '0 && old_count <= 1 : old_count == '0));

  assert_adapter_inside_inv_stale_step: assert property (
      old_leaves [*3] ##1 1'b1 |-> old_leaves
  );

  assert_adapter_inside_inv_stale_leaves: assert property (old_leaves);

  // Each slot stores the sum of all credits up to its own packet, so one step
  // of a queue changes only its two ends
  logic [QUEUES-1:0][WIDTH-1:0] queued_sum, new_sum;
  logic [QUEUES-1:0] sums_right;
  for (genvar q = 0; q < QUEUES; q++) begin : g_queue
    logic [WIDTH-1:0] in_sum, out_sum, old_sum;
    logic [SLOTS-1:0][WIDTH-1:0] up_to;
    wire [WIDTH-1:0] next_sum = in_sum + worth(put_packet);
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        {in_sum, out_sum, old_sum, up_to} <= '0;
      end else begin
        if (begins) old_sum <= puts[q] ? next_sum : in_sum;
        if (puts[q]) begin
          in_sum <= next_sum;
          up_to[queue_in[q]] <= next_sum;
        end
        if (flushes[q]) out_sum <= puts[q] ? next_sum : in_sum;
        else if (takes[q]) out_sum <= up_to[queue_out[q]];
      end
    end
    assign queued_sum[q] = in_sum - out_sum;
    assign new_sum[q] = in_sum - (old_queued[q] != '0 ? old_sum : out_sum);
    wire [SLOT_WIDTH:0] count = {queue_in[q] == queue_out[q] && maybe_full[q],
      SLOT_WIDTH'(queue_in[q] - queue_out[q])};

    // Two facts for each slot, about the credits it adds and the most that can
    // follow it, and two for the whole queue
    logic [SLOTS-1:0] adds_right, rest_right;
    for (genvar i = 0; i < SLOTS; i++) begin : g_slot
      wire [SLOT_WIDTH-1:0] place = SLOT_WIDTH'(i - queue_out[q]);
      wire filled = {1'b0, place} < count;
      wire [WIDTH-1:0] before_it = place == '0 ? out_sum :
        up_to[(i + SLOTS - 1) % SLOTS];
      assign adds_right[i] = !filled ||
        up_to[i] == WIDTH'(before_it + worth(held[q][i]));
      assign rest_right[i] = !filled || WIDTH'(in_sum - up_to[i]) <=
        WIDTH'(MOST_AT_ONCE) * WIDTH'(count - 1'b1 - place);

      assert_adapter_inside_inv_adds_stay: assert property (
        sums_right[q] |=> adds_right[i]);

      assert_adapter_inside_inv_rest_stays: assert property (
        sums_right[q] |=> rest_right[i]);
    end
    wire ends_right = count == '0 ? queued_sum[q] == '0 :
      up_to[SLOT_WIDTH'(queue_in[q] - 1'b1)] == in_sum;
    wire total_right =
      queued_sum[q] <= WIDTH'(MOST_AT_ONCE) * WIDTH'(count);
    assign sums_right[q] = &adds_right && &rest_right && ends_right &&
      total_right;

    assert_adapter_inside_inv_ends_stay: assert property (
      sums_right[q] |=> ends_right);

    assert_adapter_inside_inv_total_stays: assert property (
      sums_right[q] |=> total_right);
    always_comb if (!rst) assert_adapter_inside_inv_sums_right: assert (
        sums_right[q]);
  end

  // Packet from FDI returns no credit
  logic [WIDTH-1:0] arrived;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) arrived <= '0;
    else arrived <= comes ? worth(packet) : '0;
  end
  logic [1:0][WIDTH-1:0] in_shared, new_shared;
  always_comb begin
    for (int i = 0; i < 2; i++) begin
      in_shared[i] = shared_used[i] && shared_from_rdi[i] ?
        worth(shared_memory[i]) : '0;
      new_shared[i] = old_shared[i] ? '0 : in_shared[i];
    end
  end
  wire [WIDTH-1:0] word_pending = arrived + queued_sum[0] + queued_sum[1] +
    queued_sum[2] + in_shared[0] + in_shared[1];

  assert_adapter_inside_inv_returns_known: assert property (
      WIDTH'(block_returns) <= in_shared[shared_out]
  );

  wire [WIDTH-1:0] new_on_way = arrived + new_sum[0] + new_sum[1] +
    new_sum[2] + new_shared[0] + new_shared[1];

  // Mailbox accepts the packet in front of it at once, so the queues behind
  // the port don't fill up
  logic [SLOT_WIDTH:0] all_queued;
  always_comb begin
    all_queued = '0;
    for (int q = 0; q < QUEUES; q++) begin
      all_queued += {queue_in[q] == queue_out[q] && maybe_full[q],
        SLOT_WIDTH'(queue_in[q] - queue_out[q])};
    end
  end
  always_comb begin
    if (!rst && shared_used != '0) begin

      assert_adapter_inside_inv_shared_flows: assert (shared_takes);
  end
  end
  localparam int FEW = 1;
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_few_queued: assert (all_queued <=
          (SLOT_WIDTH+1)'(FEW));
  end
  end

  // RDI has entered Active and an old packet is still inside
  logic renewed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) renewed <= 1'b0;
    else renewed <= fresh || renewed && old_left;
  end
  wire waits_for_old = renewed && old_left;

  assert_adapter_inside_inv_stale_gone: assert property (
      waits_for_old |-> !commits && !starting
  );

  assert_adapter_inside_inv_fresh_clean: assert property (
    fresh |-> !commits && !starting);
  localparam int CREDITS = 4;

  // Old credit adds nothing to a full count
  wire balanced = waits_for_old ?
    WIDTH'(CREDITS) + new_on_way <= pin_credits :
    WIDTH'(block_credits) + WIDTH'(starting) + word_pending <= pin_credits;
  wire early_right = !early_q || new_on_way <= pin_early;
  always_comb if (!rst) assert_adapter_inside_inv_balance: assert (balanced);
  always_comb if (!rst) assert_adapter_inside_inv_early: assert (early_right);

endmodule

// Only the mailbox sends requests on RDI, and the next one waits until the last
// has left, also when that one has already timed out. Their queue therefore
// always has space, whatever the PHY does with the credits.
module own_request_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int SLOTS = 32,
  localparam int SLOT_WIDTH = $clog2(SLOTS)
) (
  input logic clk,
  input logic rst,

  // Mailbox sends a request, and a packet starts on `lp_cfg`
  input logic fires,

  // Mailbox stores that the last request hasn't left yet
  input logic still_queued,
  input logic commits,
  input packet_t commit_packet,
  input logic buffer_empty,
  input packet_t buffer_packet,
  input logic [SLOT_WIDTH-1:0] queue_in,
  input logic [SLOT_WIDTH-1:0] queue_out,
  input logic maybe_full,
  input logic puts,
  input packet_t put_packet,

  // End-to-end credit count of the block, and that of the checker
  input logic [2:0] block_credits,
  input logic [2:0] block_returns,
  input logic new_epoch,

  // RDI goes from Reset to Active at the pins
  input logic rdi_turns_active,

  // PHY has been in its RESET for a few cycles in which a packet could have
  // been sent, for half of that number and for all of them, and RDI isn't up
  // yet
  input logic some_reset,
  input logic long_reset,
  input logic [31:0] pin_credits,
  input logic pin_takes
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire in_buffer = !buffer_empty && is_request(opcode(buffer_packet));
  wire in_queue = queue_in != queue_out || maybe_full;
  wire one_in_queue = queue_in == SLOT_WIDTH'(queue_out + 1'b1);
  always_comb begin
    if (!rst) begin
    assert_adapter_inside_inv_one_local_request_queued: assert (
        !in_queue || one_in_queue && !in_buffer);
  end
  end

  // The Adapter answers every access of the Protocol Layer itself
  assert_adapter_inside_inv_own_away: assert property (
      puts |-> goes_away(put_packet)
  );

  cover_adapter_inside_inv_own_waits: cover property (in_queue [*3]);

  // From the mailbox to the start on `lp_cfg`. A Link that goes down empties
  // the queue, so its content is more exact than a count.
  wire on_path = in_buffer || in_queue;
  wire commits_mine = commits && is_request(opcode(commit_packet)) &&
    goes_away(commit_packet);

  assert_adapter_inside_inv_local_queued: assert property (
    on_path |-> still_queued);

  assert_adapter_inside_inv_local_waits: assert property (
    fires |-> !still_queued);

  assert_adapter_inside_inv_local_next: assert property (
      still_queued && on_path ##1 !still_queued |-> !on_path
  );

  assert_adapter_inside_inv_local_reset: assert property (
    some_reset |-> !on_path && !fires);

  assert_adapter_inside_inv_path_waits: assert property (fires |-> !on_path);

  assert_adapter_inside_inv_path_known: assert property (
    commits_mine |-> in_queue);

  // "The Adapter credit counters for register access request are initialized to
  // 4 on Domain Reset exit OR whenever RDI transitions from Reset to Active"
  assert_adapter_inside_inv_credit_fresh: assert property (
      rdi_turns_active ##1 !commits_mine |=> block_credits == 3'd4
  );

  // Each request that starts uses one credit, and nothing else does
  localparam int CREDITS = 4, SUM_WIDTH = 4;
  function automatic logic [SUM_WIDTH-1:0] capped(logic [SUM_WIDTH-1:0] sum);
    return sum > SUM_WIDTH'(CREDITS) ? SUM_WIDTH'(CREDITS) : sum;
  endfunction
  wire [SUM_WIDTH-1:0] with_returns = SUM_WIDTH'(block_credits) +
    SUM_WIDTH'(block_returns);

  assert_adapter_inside_inv_credit_taken: assert property (
      commits_mine && !new_epoch |=>
        SUM_WIDTH'(block_credits) == $past(capped(with_returns - 1'b1))
  );

  assert_adapter_inside_inv_credit_kept: assert property (
      !commits_mine && !new_epoch |=>
        SUM_WIDTH'(block_credits) == $past(capped(with_returns))
  );

  assert_adapter_inside_inv_credit_there: assert property (
      commits_mine |-> block_credits != '0
  );

  // Words of a packet follow its start. Until the last one is sent the
  // block has counted a request that the checker hasn't.
  logic starting;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) starting <= 1'b0;
    else starting <= commits_mine || starting && !pin_takes;
  end

  // New Link therefore starts with no local request in flight
  assert_adapter_inside_inv_path_reset: assert property (long_reset |-> !fires);
  always_comb begin
    if (!rst && long_reset) begin

      assert_adapter_inside_inv_path_idle: assert (!on_path && !starting);
  end
  end
  always_comb begin
    if (!rst) begin
    assert_adapter_inside_inv_block_credits_below_pin_credits: assert (
        32'(block_credits) + 32'(starting) <= pin_credits);
  end
  end

endmodule

// Block stores a stall of RDI until RDI has moved or has accepted a word
// again. FDI doesn't enter Active in that time, or is stalled itself.
module stall_inv
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic rdi_active,
  input logic rdi_in_retrain,
  input logic rdi_leaves,
  input logic fdi_active,
  input logic stalling,
  input logic leaving,
  input logic fdi_is_stalled,
  input logic fdi_stallreq,
  input logic fdi_stallack,

  // Stall is requested inside, and one is in progress
  input logic wanted,
  input logic fdi_in_reset,

  // RDI is in LinkError, and the path for words is shut, which FDI waits for
  // before it follows
  input logic rdi_in_error,
  input logic tx_shut,

  // FDI is still up from a Link that has ended, for the state and for the words
  input logic left_behind,
  input logic link_was_over,

  // Time that the stall of FDI has had no answer, in the checker and in the
  // block
  input logic [24:0] stall_age,
  input logic [23:0] stall_cycles,
  input logic stall_waits
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_adapter_inside_inv_leaves_seen: assert property (
      rdi_leaves |-> leaving || stalling
  );

  assert_adapter_inside_inv_leaves_stalled: assert property (
      leaving && !stalling && fdi_active |-> fdi_is_stalled
  );

  assert_adapter_inside_inv_is_stalled: assert property (
      fdi_is_stalled |-> fdi_stallreq && fdi_stallack
  );

  assert_adapter_inside_inv_left_seen: assert property (
      $past(rdi_active) && rdi_in_retrain |-> $past(leaving || stalling)
  );

  assert_adapter_inside_inv_no_entry: assert property (
      (leaving || stalling) && !fdi_active |=> !fdi_active
  );

  // Outside Active a stall is requested only until the one that began has
  // ended, and in Reset it has ended
  assert_adapter_inside_inv_none_wanted: assert property (
      !fdi_active && !(fdi_stallreq || $past(fdi_active)) |-> !wanted
  );

  // Path may have opened in the clock before RDI fell, and then needs one
  // clock to shut again. This is true only with one shared clock.
  if (verif_cfg_pkg::SEPARATE == 0) begin : g_one_clock
    assert_adapter_inside_inv_shut_in_error: assert property (
        rdi_in_error ##1 rdi_in_error |-> tx_shut
    );
  end

  assert_adapter_inside_inv_reset_unstalled: assert property (
      fdi_in_reset |-> !fdi_stallreq && !fdi_stallack
  );

  // This holds until FDI has followed. If FDI is still up from the Link before,
  // it doesn't belong to this one and may be between two stalls.
  assert_adapter_inside_inv_retrain_seen: assert property (
      rdi_in_retrain && fdi_active && !left_behind |-> fdi_is_stalled
  );

  // Block may start its count a little earlier, and the count stops at its
  // largest value
  localparam logic [24:0] LONGEST = 25'(24'hFFFFFF);

  assert_adapter_inside_inv_stall_counted: assert property (
      fdi_stallreq != fdi_stallack |-> stall_waits &&
        25'(stall_cycles) >= (stall_age > LONGEST ? LONGEST : stall_age)
  );

  // The two flags for that have the same value
  assert_adapter_inside_inv_behind_over: assert property (
      fdi_active |-> left_behind == link_was_over
  );

endmodule

// Every reason of the block for a stall of FDI has its cause in the checker, so
// each stall that is requested is one that the checker requires
module stall_cause_inv (
  input logic clk,
  input logic rst,
  input logic fdi_active,
  input logic rdi_active,
  input logic rdi_in_error,
  input logic fdi_stallreq,

  // Stall in the checker. The cause exists now, in the last clocks, or
  // since the last stall.
  input logic stall_cause,
  input logic stall_cause_ago,
  input logic stall_owed,

  // Changes to a down state in the checker. In all of these bit 0 is
  // LinkReset and bit 1 is Disabled.
  input logic [1:0] ours,
  input logic [1:0] theirs,
  input logic [1:0] has_to_go,
  input logic [1:0] live,
  input logic [1:0] to_show,
  input logic [1:0] at_state,
  input logic link_over,

  // Flags of the block for them
  input logic [1:0] asked,
  input logic [1:0] pending,
  input logic [1:0] req_sent,
  input logic [1:0] rsp_received,
  input logic [1:0] req_received,
  input logic [1:0] rsp_left,
  input logic [1:0] agreed,

  // LinkError waits until the path for the local words is shut
  input logic error_waits,

  // RDI may leave Active after its stall, or its stall is in progress
  input logic leaving,
  input logic stalling,
  input logic trigger,
  input logic wanted
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_adapter_inside_inv_live_is_remote: assert property (
      (live & ~theirs & ~at_state) == '0 || link_over
  );

  // RDI in LinkError clears what is due at once, while the flags stay until FDI
  // is in LinkError as well
  wire [1:0] wanted_down = ours | theirs | has_to_go | to_show;
  wire [1:0] marks = asked | pending | req_sent | rsp_received | rsp_left |
    agreed;

  assert_adapter_inside_inv_marks_caused: assert property (
      (marks & ~(wanted_down | at_state)) == '0 || rdi_in_error || error_waits
  );

  assert_adapter_inside_inv_requests_caused: assert property (
      fdi_active && rdi_active |-> (req_received & ~wanted_down) == '0
  );

  assert_adapter_inside_inv_leaving_pending: assert property (
      leaving && !stalling && fdi_active |-> stall_owed
  );

  assert_adapter_inside_inv_trigger_caused: assert property (
      trigger && fdi_active |-> stall_cause || stall_owed
  );

  assert_adapter_inside_inv_next_caused: assert property (
      $fell(fdi_stallreq) && wanted && fdi_active |-> stall_cause_ago
  );

  assert_adapter_inside_inv_wanted_pending: assert property (
      wanted && fdi_active |-> stall_owed
  );

endmodule

// FDI has to follow once RDI has gone down, and may take long to do it. The
// block stores the state that both sides agreed on, so FDI enters no other
// state.
module down_owed_inv #(
  parameter int COUNT_WIDTH = 6
) (
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_sts,
  input logic [3:0] fdi_sts,
  input logic down_owed,
  input logic [1:0] agreed,
  input logic rdi_up,
  input logic [COUNT_WIDTH-1:0] reset_cycles,
  input logic fdi_stallreq,
  input logic fdi_stallack,

  // Handshake that opens and closes the receiver
  input logic fdi_rx_req,
  input logic fdi_rx_sts
);
  import spec_fdi_pkg::*;

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Cycles since then, as the block needs a few of them to detect the
  // agreement
  localparam int AGREES_WITHIN = 4;
  logic [2:0] age;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) age <= '0;
    else if (!down_owed) age <= '0;
    else if (age != '1) age <= age + 1'b1;
  end

  wire fdi_up = is_active(fdi_sts) || fdi_sts == STS_RETRAIN;

  assert_adapter_inside_inv_rdi_known: assert property (
    rdi_sts inside {STS_RESET, STS_ACTIVE,
    STS_PMNAK, STS_RETRAIN, STS_LINKRESET, STS_DISABLED, STS_LINKERROR});

  assert_adapter_inside_inv_up_after_reset: assert property (
      $rose(rdi_up) |-> $past(reset_cycles) > AGREES_WITHIN + 1
  );

  assert_adapter_inside_inv_from_reset: assert property (
      $past(fdi_sts) == STS_RESET && fdi_sts == STS_ACTIVE |-> !down_owed
  );

  assert_adapter_inside_inv_age_counts: assert property (
      down_owed && fdi_up && !rdi_up |->
        age >= AGREES_WITHIN || age + 1'b1 >= reset_cycles
  );

  assert_adapter_inside_inv_age_reached: assert property (
      down_owed && fdi_up && rdi_up |-> age >= AGREES_WITHIN
  );

  assert_adapter_inside_inv_pending_agreed: assert property (
      down_owed && fdi_up && age >= AGREES_WITHIN |->
        agreed != '0 || rdi_sts == STS_LINKERROR
  );

  assert_adapter_inside_inv_from_retrain: assert property (
      $past(fdi_sts) == STS_RETRAIN && fdi_sts == STS_ACTIVE |-> !down_owed
  );

  // Change to a down state needs a stall and a closed receiver. A stall for a
  // Retrain may still be ending as RDI falls, and FDI stays up after that one.
  // The next stall begins with the agreed state, and is the last.
  localparam int STEP_WITHIN = 4;
  wire fdi_active = is_active(fdi_sts);
  wire settled = down_owed && fdi_active && agreed != '0;
  logic last_stall;
  wire is_last = $rose(fdi_stallreq) ? $past(settled) : last_stall;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) last_stall <= 1'b0;
    else last_stall <= down_owed && fdi_stallreq && is_last;
  end

  assert_adapter_inside_inv_pending_requests: assert property (
      (settled && !fdi_stallreq && !fdi_stallack) [*STEP_WITHIN] |=>
        !settled || fdi_stallreq
  );

  assert_adapter_inside_inv_pending_closes: assert property (
      (settled && fdi_rx_req && fdi_rx_sts) [*STEP_WITHIN] |=>
        !settled || !fdi_rx_req
  );

  assert_adapter_inside_inv_pending_stays_closed: assert property (
      settled && $past(settled) && fdi_rx_req |-> $past(fdi_rx_req)
  );

  assert_adapter_inside_inv_pending_last: assert property (
      $fell(fdi_stallreq) && last_stall && fdi_active |=> !fdi_active
  );

  assert_adapter_inside_inv_pending_leaves: assert property (
      (settled && fdi_stallreq && is_last && fdi_stallack && !fdi_rx_req &&
       !fdi_rx_sts) [*STEP_WITHIN] |=> !fdi_active
  );

  assert_adapter_inside_inv_pending_first_ends: assert property (
      (settled && fdi_stallreq && !is_last && fdi_stallack && !fdi_rx_req &&
       !fdi_rx_sts) [*STEP_WITHIN] |=> !fdi_active || !fdi_stallreq
  );

  assert_adapter_inside_inv_pending_let_go: assert property (
      (!fdi_active && fdi_stallreq && fdi_stallack) [*STEP_WITHIN + 2] |=>
        !fdi_stallreq
  );

  // These steps happen one after the other
  wire shut = !fdi_rx_req && !fdi_rx_sts;

  assert_adapter_inside_inv_pending_settles: assert property (
      (down_owed && fdi_active) [*2 * STEP_WITHIN] |->
        settled || rdi_sts == STS_LINKERROR
  );

  assert_adapter_inside_inv_ends_shut: assert property (
      settled |-> s_eventually (!settled || shut)
  );

  assert_adapter_inside_inv_ends_requested: assert property (
      settled |-> s_eventually (!settled || fdi_stallreq && is_last)
  );

  assert_adapter_inside_inv_ends_acked: assert property (
      settled && fdi_stallreq && is_last |->
        s_eventually (!settled || fdi_stallack && fdi_stallreq && is_last)
  );

  assert_adapter_inside_inv_ends_both: assert property (
      settled |-> s_eventually (!settled ||
        fdi_stallack && fdi_stallreq && is_last && shut)
  );

  assert_adapter_inside_inv_pending_settled: assert property (
      $past(settled) && down_owed && fdi_active |-> settled
  );

endmodule

// Proof helpers that the stall of FDI lets every word pass and that the stall
// of RDI is answered. The first ones hold within a few cycles, and the eventual
// ones follow from those alone.
module stall_answer_inv (
  input logic clk,
  input logic rst,

  // Each interface is in Active or PMNAK, and FDI is still there from an ended
  // Link
  input logic rdi_up,
  input logic fdi_up,
  input logic link_was_over,

  // Internal signals of the block for the two states
  input logic both_active,
  input logic rdi_down,
  input logic fdi_held,
  input logic gate_open,
  input logic gate_shut,
  input logic leaving,
  input logic stalling,

  // Stall of FDI, as needed by the block, requested, and acknowledged
  input logic wanted,
  input logic asking,
  input logic is_stalled,
  input logic fdi_stallreq,
  input logic fdi_stallack,
  input logic fdi_offer,
  input logic fdi_trdy,

  // Stall of RDI, which may end before RDI moves
  input logic rdi_stallreq,
  input logic rdi_stallack,
  input logic rdi_offer,
  input logic rdi_trdy,
  input logic rdi_was_full,
  input logic rdi_carried_on
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // While the stall of RDI is acknowledged FDI is stalled, and it stays so
  // until RDI moves
  assert_adapter_inside_inv_active_both: assert property (
      rdi_up && fdi_up && !link_was_over |-> both_active
  );

  assert_adapter_inside_inv_acked_held: assert property (
      rdi_stallack && rdi_up && fdi_up && !link_was_over |-> is_stalled
  );

  assert_adapter_inside_inv_full_leaves: assert property (
      rdi_was_full && !rdi_carried_on && fdi_up |-> leaving || stalling
  );

  // Word that waits during the stall of FDI. With RDI up it is also offered
  // there, and otherwise the drain accepts it.
  wire asked = fdi_stallreq && !fdi_stallack;
  wire waits = asked && fdi_offer;

  assert_adapter_inside_inv_want_kept: assert property (asking |-> wanted);

  assert_adapter_inside_inv_want_down: assert property (
    asked && rdi_down |-> wanted);

  assert_adapter_inside_inv_taken_down: assert property (
      (waits && rdi_down) [*5] |-> fdi_trdy
  );

  assert_adapter_inside_inv_opens: assert property (
      (asked && both_active) [*4] |-> gate_open
  );

  assert_adapter_inside_inv_no_gap: assert property (
      (waits && !both_active && !rdi_down) [*4] |-> 1'b0
  );

  assert_adapter_inside_inv_both_up: assert property (
    both_active |-> rdi_up && fdi_up);

  assert_adapter_inside_inv_gone_stays: assert property (
      waits && !both_active |=> !waits || !both_active
  );

  assert_adapter_inside_inv_down_stays: assert property (
      waits && rdi_down |=> !waits || rdi_down
  );

  assert_adapter_inside_inv_offered: assert property (
      (waits && both_active) [*4] |-> rdi_offer
  );

  assert_adapter_inside_inv_taken_too: assert property (
      (waits && both_active) [*4] |-> fdi_trdy == rdi_trdy
  );

  assert_adapter_inside_inv_no_ack: assert property (
      (waits && both_active) [*2] |-> !rdi_stallack
  );

  assert_adapter_inside_inv_out_in_stall: assert property (
      waits && both_active && rdi_stallreq |->
        s_eventually (fdi_trdy || !waits || !both_active)
  );

  assert_adapter_inside_inv_out_in_active: assert property (
      waits && both_active && !rdi_stallreq |->
        s_eventually (fdi_trdy || !waits || !both_active || rdi_stallreq)
  );

  assert_adapter_inside_inv_out_in_up: assert property (
      waits && both_active |-> s_eventually (fdi_trdy || !waits || rdi_down)
  );

  // Stall of RDI can be answered once FDI is stalled or down
  wire open_stall = rdi_stallreq && !rdi_stallack;
  wire ready = open_stall && (fdi_held || !both_active);

  assert_adapter_inside_inv_ready_stays: assert property (
    ready |=> ready || !open_stall);

  assert_adapter_inside_inv_soon_shut: assert property (
    ready [*4] |-> gate_shut);

  assert_adapter_inside_inv_soon_answered: assert property (
    ready [*8] |-> 1'b0);

  // Until then an older stall of FDI ends, and a new one is requested and
  // acknowledged
  wire not_yet = open_stall && both_active && !fdi_held;

  assert_adapter_inside_inv_held_soon: assert property (
      (open_stall && both_active && fdi_stallreq && fdi_stallack) [*8] |->
        fdi_held
  );

  assert_adapter_inside_inv_requests_soon: assert property (
      (open_stall && both_active && !fdi_stallreq && !fdi_stallack) [*8] |->
        1'b0
  );

  assert_adapter_inside_inv_want_held: assert property (
    not_yet [*2] |-> wanted);

  assert_adapter_inside_inv_want_keeps: assert property (
      not_yet && wanted && fdi_stallreq |=> !not_yet || fdi_stallreq
  );

  assert_adapter_inside_inv_rise_late: assert property (
      $rose(fdi_stallreq) |-> !$past(fdi_stallack)
  );

  assert_adapter_inside_inv_stale_ends: assert property (
      not_yet && !fdi_stallreq && fdi_stallack |->
        s_eventually (!not_yet || !fdi_stallreq && !fdi_stallack)
  );

  assert_adapter_inside_inv_new_requested: assert property (
      not_yet && !fdi_stallreq && !fdi_stallack |->
        s_eventually (!not_yet || fdi_stallreq && !fdi_stallack)
  );

  assert_adapter_inside_inv_new_answered: assert property (
      not_yet && fdi_stallreq && !fdi_stallack |->
        s_eventually (!not_yet || fdi_stallreq && fdi_stallack)
  );

  assert_adapter_inside_inv_new_held: assert property (
      not_yet && fdi_stallreq && fdi_stallack |-> s_eventually !not_yet
  );

  assert_adapter_inside_inv_ready_comes: assert property (
      open_stall |-> s_eventually (ready || !open_stall)
  );

  // Acknowledge falls soon after the request
  assert_adapter_inside_inv_goes_soon: assert property (
      (!rdi_stallreq && rdi_stallack) [*2] |-> 1'b0
  );

  assert_adapter_inside_inv_goes_stays: assert property (
      !rdi_stallreq && !rdi_stallack |=> !rdi_stallack
  );

endmodule

// The three timers of the block are never ahead of the counts of the checker,
// so no timeout is early. A count at its largest value proves nothing.
module timers_inv #(
  parameter int AGE_WIDTH = 25,

  // The most cycles of a message from the pins to the timers
  parameter int TAKEN = 8
) (
  input logic clk,
  input logic rst,

  // Exchange
  input logic [23:0] exchange_timer,
  input logic [AGE_WIDTH-1:0] exchange_age,
  input logic [TAKEN-1:0] exchange_stall_ago,

  // Request that waits for its answer, for Active, LinkReset and Disabled,
  // and whether the block has registered that it was sent
  input logic [23:0] response_timer,
  input logic [2:0] waits,
  input logic [2:0] left,
  input logic open_q,
  input logic [AGE_WIDTH-1:0] open_age,
  input logic [TAKEN-1:0] open_stall_ago,
  input logic [TAKEN-1:0] closed_ago,
  input logic [AGE_WIDTH-1:0] closed_age,
  input logic [2:0][AGE_WIDTH-1:0] unsent_age,
  input logic [AGE_WIDTH-1:0] busy_age,

  // Active request of the remote
  input logic [23:0] entry_timer,
  input logic request_seen,
  input logic request_heard,
  input logic missing,
  input logic [AGE_WIDTH-1:0] missing_age,
  input logic [TAKEN-1:0] missing_stall_ago,
  input logic [TAKEN-1:0] missing_ago,
  input logic [AGE_WIDTH-1:0] missed_age
);

  function automatic logic is_behind(logic [23:0] timer,
                                     logic [AGE_WIDTH-1:0] age);
    return AGE_WIDTH'(timer) <= age || age == '1;
  endfunction
  function automatic logic is_just_behind(logic [23:0] timer,
                                          logic [AGE_WIDTH-1:0] age);
    return AGE_WIDTH'(timer) <= age + AGE_WIDTH'(TAKEN) || age == '1;
  endfunction

  // Block has registered the request of the remote soon after it arrived,
  // and then no longer waits for it
  localparam int HEARD = 3;
  logic [HEARD-1:0] seen_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) seen_ago <= '0;
    else seen_ago <= request_seen ? HEARD'({seen_ago, 1'b1}) : '0;
  end
  always_comb begin
    if (!rst && request_seen && seen_ago[HEARD-1]) begin

      assert_adapter_inside_inv_request_received: assert (request_heard);
  end
  end

  wire is_out = (waits & left) != '0;
  wire is_kept = (waits & ~left) != '0;

  wire exchange_right = is_behind(exchange_timer, exchange_age);
  wire response_right = !is_out || response_timer == '0 || (open_q ?
    is_behind(response_timer, open_age) :
    closed_ago != '0 && is_behind(response_timer, closed_age));
  wire lane_right = !is_kept || is_just_behind(response_timer, busy_age);
  logic [2:0] asked_right;
  always_comb begin
    for (int i = 0; i < 3; i++) begin
      asked_right[i] = !(waits[i] && !left[i]) ||
        is_just_behind(response_timer, unsent_age[i]);
    end
  end
  wire entry_right = entry_timer == '0 || (missing ?
    is_behind(entry_timer, missing_age) :
    missing_ago != '0 && is_behind(entry_timer, missed_age));

  // Stall has restarted the timer by the time the checker counts it
  logic [2:0] stall_right;
  always_comb begin
    stall_right = '1;
    for (int i = HEARD; i < TAKEN; i++) begin
      if (exchange_stall_ago[i] && exchange_timer > 24'(i)) begin
        stall_right[0] = 1'b0;
      end
      if (is_out && open_q && open_stall_ago[i] &&
          response_timer > 24'(i)) begin
        stall_right[1] = 1'b0;
      end
      if (missing && missing_stall_ago[i] && entry_timer > 24'(i)) begin
        stall_right[2] = 1'b0;
      end
    end
  end
  localparam int FACTS = 10;
  wire [FACTS-1:0] right = {stall_right, entry_right, asked_right, lane_right,
                            response_right, exchange_right};
  for (genvar i = 0; i < FACTS; i++) begin : g_fact
    always_comb if (!rst) assert_adapter_inside_inv_timer: assert (right[i]);
  end

endmodule

module adapter_inside_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int CREDITS = 32,
  localparam int CREDIT_WIDTH = $clog2(CREDITS + 1)
) (
  input logic clk,
  input logic rst,
  input logic rdi_active,
  input logic rdi_up,

  // FDI is in LinkReset or further down, and in Disabled or further down
  input logic [1:0] fdi_down,

  // Ports as the checker samples them
  input logic [1:0] tx_word,
  input logic [4:0] tx_opcode,
  input packet_t tx_held,
  input logic tx_done,
  input packet_t tx_packet,
  input logic [CREDIT_WIDTH-1:0] tx_credits,
  input logic wake_req,
  input logic wake_ack,
  input logic [1:0] rx_word,
  input logic rx_rest,

  // Words after a damaged header, and one at a known position
  input logic rx_unsure,
  input logic rx_damaged,
  input logic parity_shown,
  input logic error_told,
  input logic [4:0] rx_opcode,
  input packet_t rx_held,
  input logic rx_done,
  input logic rx_good,
  input packet_t rx_packet,

  // Local Active request, its answer, the request of the remote and the
  // local answer
  input logic [3:0] round,

  // Local answer belonged to the round before, or Active of FDI has used it
  input logic answer_spent,
  input logic request_open,
  input logic [7:0] request_sub,

  // For LinkReset and for Disabled
  input logic [1:0] agreed,
  input logic caps_sent,
  input logic [63:0] caps_sent_bits,
  input logic caps_got,
  input logic [63:0] caps_got_bits,

  // Port logic of the block for the sideband of RDI
  input logic out_busy,
  input logic [1:0] out_beat,
  input logic [1:0] out_last_beat,

  // Unsent words of the packet, with the next word first
  input packet_t out_rest,
  input logic [CREDIT_WIDTH-1:0] out_credits,

  // Packet that is loaded next
  input logic next_valid,
  input packet_t next_packet,
  input logic [1:0] next_last_beat,
  input logic in_busy,
  input logic [1:0] in_beat,
  input logic [3:0][31:0] in_words,
  input logic arrived,
  input packet_t arrived_packet,

  // Packets that the mailbox and the register target send
  input logic request_sends,
  input packet_t request_packet,
  input logic completion_sends,
  input packet_t completion_packet,
  input logic buffer_empty,
  input packet_t buffer_packet,

  // Interface of the link manager
  input logic manager_sends,
  input packet_t manager_send_packet,
  input logic manager_ready,
  input logic manager_left,
  input packet_t manager_left_packet,
  input logic manager_receives,
  input packet_t manager_receive_packet,

  // Flags of the link manager, in the order Active, LinkReset and Disabled
  input logic [2:0] req_sent,
  input logic [2:0] req_left,
  input logic [2:0] rsp_received,
  input logic [2:0] req_received,
  input logic [2:0] rsp_sent,
  input logic [2:0] rsp_left,
  input logic [1:0] fsm_agreed,
  input logic init_caps_sent,
  input logic [63:0] init_caps_sent_bits,
  input logic init_caps_got,
  input logic [63:0] init_caps_got_bits
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  ///////////////////////////////
  // Word counts of both ports //
  ///////////////////////////////
  localparam logic [1:0] LAST_NO_DATA = 2'd1, LAST_DATA = 2'd3;

  // Packet that is being sent, with sent and unsent words together
  packet_t out_packet;
  assign out_packet = tx_held | out_rest << {tx_word, 5'b0};
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_tx_word: assert (tx_word == (out_busy ?
          out_beat : '0));
  end
  end
  always_comb begin
    if (!rst && tx_word != '0) begin

      assert_adapter_inside_inv_tx_opcode: assert (tx_opcode == tx_held[4:0]);
  end
  end
  always_comb begin
    if (!rst && next_valid) begin

      assert_adapter_inside_inv_next_length: assert (next_last_beat ==
        (has_data(next_packet[4:0]) ? LAST_DATA : LAST_NO_DATA));
  end
  end
  always_comb begin
    if (!rst && out_busy) begin

      assert_adapter_inside_inv_tx_length: assert (out_last_beat ==
          (has_data(out_packet[4:0]) ?
        LAST_DATA : LAST_NO_DATA));
  end
  end
  always_comb begin
    if (!rst && out_busy) begin

      assert_adapter_inside_inv_tx_beat: assert (out_beat <= out_last_beat);
  end
  end

  // Length of a good packet with an unknown opcode isn't defined, and a gap
  // follows its header
  logic [2:1] rx_done_q;
  packet_t [2:1] rx_packet_q;
  wire rx_lost_q = rx_done_q[1] && !is_known_opcode(opcode(rx_packet_q[1])) &&
    control_parity_good(rx_packet_q[1]);

  // Words after a bad header are the rest of its packet
  always_comb begin
    if (!rst && rx_rest) begin

      assert_adapter_inside_inv_rx_given_up: assert (rx_word > LAST_NO_DATA &&
        !control_parity_good(rx_held));
  end
  end
  always_comb begin
    if (!rst && rx_word > LAST_NO_DATA) begin

      assert_adapter_inside_inv_rx_long: assert (has_data(rx_opcode) ||
          rx_rest);
  end
  end
  always_comb begin
    if (!rst && !rx_lost_q) begin

      assert_adapter_inside_inv_rx_word: assert (rx_word == in_beat);
  end
  end
  always_comb if (!rst &&
      rx_word != '0) assert_adapter_inside_inv_rx_busy: assert (in_busy);
  always_comb begin
    if (!rst && rx_word != '0) begin

      assert_adapter_inside_inv_rx_opcode: assert (rx_opcode ==
          in_words[0][4:0]);
  end
  end
  for (genvar i = 0; i < 4; i++) begin : g_word
    always_comb begin
      if (!rst && i >= tx_word) begin

        assert_adapter_inside_inv_tx_held: assert (tx_held[32*i +: 32] == '0);
    end
    end
    always_comb begin
      if (!rst) begin

        assert_adapter_inside_inv_rx_held: assert (rx_held[32*i +: 32] ==
            (i < rx_word ?
          in_words[i] : '0));
    end
    end
  end

  // Same where the position in the packet is certain, whatever the length
  // of a damaged one is. prove.tcl leaves that length undriven for these, so
  // they use no other fact.
  always_comb begin
    if (!rst && !rx_unsure && !rx_lost_q) begin

      assert_adapter_inside_inv_sure_word: assert (rx_word == in_beat);
  end
  end
  always_comb begin
    if (!rst && !rx_unsure && rx_word != '0) begin

      assert_adapter_inside_inv_sure_opcode: assert (in_busy &&
          rx_opcode == in_words[0][4:0]);
  end
  end
  for (genvar i = 0; i < 3; i++) begin : g_sure
    always_comb begin
      if (!rst && !rx_unsure) begin

        assert_adapter_inside_inv_sure_held: assert (rx_held[32*i +: 32] ==
            (i < rx_word ?
          in_words[i] : '0));
    end
    end
  end
  always_comb if (!rst &&
      !rx_unsure) assert_adapter_inside_inv_sure_rest: assert (!rx_rest);
  localparam int SURE_TOLD_WITHIN = 8;

  assert_adapter_inside_inv_sure_shown: assert property (
    rx_damaged |=> parity_shown);

  assert_adapter_inside_inv_sure_notified: assert property (
      rx_damaged |-> ##[1:SURE_TOLD_WITHIN] error_told
  );
  always_comb begin
    if (!rst && next_valid) begin

      assert_adapter_inside_inv_next_known: assert (
          is_known_opcode(next_packet[4:0]));
  end
  end

  // All requests of the mailbox go to the remote
  function automatic logic is_away(packet_t p);
    return is_request(opcode(p)) && goes_away(p);
  endfunction
  always_comb begin
    if (!rst && !buffer_empty) begin

      assert_adapter_inside_inv_buffer_known: assert (is_away(buffer_packet) ||
        is_completion(opcode(buffer_packet)) ||
        is_message(opcode(buffer_packet)) &&
          dstid(buffer_packet) == ID_REMOTE_ADAPTER);
  end
  end

  assert_adapter_inside_inv_request_known: assert property (
      request_sends |-> is_away(request_packet)
  );

  assert_adapter_inside_inv_completion_known: assert property (
      completion_sends |-> is_completion(opcode(completion_packet))
  );

  // Completions of the mailbox go to the Protocol Layer or to the Adapter
  // of the remote
  function automatic logic is_answer_to(packet_t p);
    return dstid(p) inside {'0, ID_REMOTE_ADAPTER};
  endfunction

  assert_adapter_inside_inv_completion_to: assert property (
      completion_sends |-> is_answer_to(completion_packet)
  );
  always_comb begin
    if (!rst && !buffer_empty && is_completion(opcode(buffer_packet))) begin

      assert_adapter_inside_inv_buffer_to: assert (is_answer_to(buffer_packet));
  end
  end

  assert_adapter_inside_inv_completion_pays: assert property (
      completion_sends |-> answer_pays(completion_packet)
  );
  always_comb begin
    if (!rst && !buffer_empty) begin

      assert_adapter_inside_inv_buffer_pays: assert (
          answer_pays(buffer_packet));
  end
  end

  // Block uses a credit when it accepts a packet, a cycle ahead of the port
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_credits: assert (out_credits == tx_credits -
        CREDIT_WIDTH'(out_busy && out_beat == '0 &&
        !is_completion(out_rest[4:0])));
  end
  end

  // Physical Layer may take three cycles to acknowledge a wake request, and
  // RDI may enter Active during that time
  localparam int WAKE_ACK_MAX = 3;

  assert_adapter_inside_inv_wake_requested: assert property (
    rdi_up |-> wake_req);

  assert_adapter_inside_inv_wake_held: assert property (
      rdi_up [*WAKE_ACK_MAX + 1] |-> wake_ack
  );

  // Link manager receives each packet two cycles after its last word
  logic [2:1] tx_done_q, rx_good_q;
  packet_t [2:1] tx_packet_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {tx_done_q, rx_good_q, rx_done_q} <= '0;
      {tx_packet_q, rx_packet_q} <= '0;
    end else begin
      tx_done_q <= {tx_done_q[1], tx_done};
      rx_good_q <= {rx_good_q[1], rx_good};
      rx_done_q <= {rx_done_q[1], rx_done};
      tx_packet_q <= {tx_packet_q[1], tx_packet};
      rx_packet_q <= {rx_packet_q[1], rx_packet};
    end
  end

  // Words of a packet stay for the cycle after its last one, and a bad
  // header is the end of its packet
  for (genvar i = 0; i < 4; i++) begin : g_whole
    always_comb begin
      if (!rst && rx_done_q[1] &&
          i <= (has_data(rx_packet_q[1][4:0]) &&
            control_parity_good(rx_packet_q[1]) ?
                LAST_DATA : LAST_NO_DATA)) begin

        assert_adapter_inside_inv_rx_whole: assert (in_words[i] ==
            rx_packet_q[1][32*i +: 32]);
    end
    end
  end
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_left_when: assert (manager_left ==
          tx_done_q[2]);
  end
  end

  // Link manager receives the header as it was queued, before its parity
  // bits were added
  localparam int HEADER_BITS = 62;
  always_comb begin
    if (!rst && manager_left) begin

      assert_adapter_inside_inv_left_what: assert (
          manager_left_packet[HEADER_BITS-1:0] ==
        tx_packet_q[2][HEADER_BITS-1:0]);
  end
  end

  // Block has the whole packet a cycle before it passes it to the link
  // manager, which never receives a message for another destination. It may
  // receive an undefined one, and the rules at the pins check that this has no
  // effect.
  function automatic logic undeliverable(packet_t p);
    return is_message(opcode(p)) && (dstid(p) != ID_REMOTE_ADAPTER ||
      !is_link_source(srcid(p)));
  endfunction
  function automatic logic undefined(packet_t p);
    return is_message(opcode(p)) && !undeliverable(p) &&
      !sideband_packet_pkg::is_adapter_message(p);
  endfunction
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_arrived_good: assert (rx_good_q[1] ==
        (rx_done_q[1] && parity_good(rx_packet_q[1]) &&
         !undeliverable(rx_packet_q[1]) && !undefined(rx_packet_q[1])));
  end
  end

  // For an unknown opcode the block checks only the parity of the header
  always_comb begin
    if (!rst && arrived) begin

      assert_adapter_inside_inv_arrived_when: assert (rx_done_q[1] &&
        (parity_good(rx_packet_q[1]) || !is_known_opcode(opcode(rx_packet_q[1]))
         && control_parity_good(rx_packet_q[1])));
  end
  end
  always_comb begin
    if (!rst && arrived) begin

      assert_adapter_inside_inv_arrived_what: assert (arrived_packet ==
          rx_packet_q[1]);
  end
  end
  always_comb begin
    if (!rst && manager_receives) begin

      assert_adapter_inside_inv_receives_when: assert (rx_good_q[2] ||
        rx_done_q[2] && parity_good(rx_packet_q[2]) &&
        undefined(rx_packet_q[2]));
  end
  end
  always_comb begin
    if (!rst && manager_receives) begin

      assert_adapter_inside_inv_receives_what: assert (manager_receive_packet ==
          rx_packet_q[2]);
  end
  end

  // Link manager creates these messages and no others
  function automatic logic is_adapter_message(packet_t p);
    return opcode(p) == OP_MESSAGE && msgcode(p) inside {CODE_ADAPTER0_REQ,
        CODE_ADAPTER0_RSP, CODE_PARITY_RSP} ||
      opcode(p) == OP_MESSAGE_64 && msgcode(p) == CODE_ADV_CAP;
  endfunction

  assert_adapter_inside_inv_sends_message: assert property (
      manager_sends |-> is_adapter_message(manager_send_packet)
  );

  ////////////////////////
  // Link manager flags //
  ////////////////////////
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_one_awaited: assert ($onehot0(req_sent &
          ~rsp_received));
  end
  end
  for (genvar i = 0; i < 3; i++) begin : g_kind
    always_comb begin
      if (!rst && req_left[i]) begin

        assert_adapter_inside_inv_left_sent: assert (req_sent[i]);
    end
    end
    always_comb begin
      if (!rst && rsp_received[i]) begin

        assert_adapter_inside_inv_received_left: assert (req_left[i]);
    end
    end

    // Not proven for Active, as no other rule depends on it there
    if (i != 0) begin : g_down
      always_comb begin
        if (!rst && rsp_left[i]) begin

          assert_adapter_inside_inv_resp_left_sent: assert (rsp_sent[i]);
      end
      end
    end
    always_comb begin
      if (!rst && rsp_sent[i]) begin

        assert_adapter_inside_inv_resp_sent_requested: assert (req_received[i]);
    end
    end
  end

  //////////////////////////////////
  // Link manager flags and ports //
  //////////////////////////////////
  logic [2:1][3:0] round_q;
  logic [2:1][1:0] agreed_q, open_q, down_q;
  logic [2:1] rdi_up_q;

  // Local open request, for LinkReset and for Disabled
  wire [1:0] open_down = {2{request_open}} &
    {request_sub == SUB_DISABLE, request_sub == SUB_LINKRESET};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {round_q, agreed_q, open_q, down_q, rdi_up_q} <= '0;
    end else begin
      round_q <= {round_q[1], round};
      agreed_q <= {agreed_q[1], agreed};
      open_q <= {open_q[1], open_down};
      down_q <= {down_q[1], fdi_down};
      rdi_up_q <= {rdi_up_q[1], rdi_up};
    end
  end
  wire [3:0] active_flags = {req_left[0], rsp_received[0], req_received[0],
                             rsp_left[0]};

  // Response stays valid through a Retrain, but not beyond the end of the
  // Link. The flag stays high for the two cycles of its delay after that.
  always_comb begin
    if (!rst && rsp_sent[0]) begin

      assert_adapter_inside_inv_resp_in_active: assert (rdi_up_q[2] ||
          rdi_up_q[1]);
  end
  end

  // Local response counts in the round before the sender is notified that
  // it was sent. One that began while FDI was in Active still belongs to the
  // old round. The checker drops that round at once, and the flags stay until
  // FDI is in Retrain too.
  logic [2:1] spent_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) spent_q <= '0;
    else spent_q <= {spent_q[1], answer_spent};
  end
  always_comb begin
    if (!rst && rsp_sent[0] && !rsp_left[0] && tx_done_q[1] &&
        is_msg(tx_packet_q[1], CODE_ADAPTER0_RSP, SUB_ACTIVE)) begin

      assert_adapter_inside_inv_answer_leaves_1: assert (round[0] ||
          answer_spent);
  end
  end
  always_comb begin
    if (!rst && rsp_sent[0] && !rsp_left[0] && tx_done_q[2] &&
        is_msg(tx_packet_q[2], CODE_ADAPTER0_RSP, SUB_ACTIVE)) begin

      assert_adapter_inside_inv_answer_leaves_2: assert (round_q[1][0] ||
          spent_q[1]);
  end
  end
  always_comb begin
    if (!rst && active_flags[0]) begin

      assert_adapter_inside_inv_answer_in_round: assert (round_q[2][0] ||
          spent_q[2]);
  end
  end
  always_comb begin
    if (!rst && active_flags[1]) begin

      assert_adapter_inside_inv_requested_in_round: assert (round_q[2][1] ||
          spent_q[2]);
  end
  end

  // Local request and its answer never remain after their round
  for (genvar i = 2; i < 4; i++) begin : g_round
    always_comb begin
      if (!rst && active_flags[i]) begin

        assert_adapter_inside_inv_round: assert (round_q[2][i]);
    end
    end
  end
  for (genvar i = 0; i < 2; i++) begin : g_down
    // Any event that ends the wait for an answer has been visible on the ports
    // by then
    always_comb begin
      if (!rst && req_left[i+1] && !rsp_received[i+1]) begin

        assert_adapter_inside_inv_down_open: assert (open_q[2][i] ||
            agreed_q[2][i] ||
          !rdi_up_q[2] || down_q[2][i] || fdi_down[i]);
    end
    end
    always_comb begin
      if (!rst && (rsp_received[i+1] || rsp_left[i+1])) begin

        assert_adapter_inside_inv_down_answered: assert (agreed_q[2][i] ||
            !rdi_up_q[2] ||
          fdi_down[i]);
    end
    end

    assert_adapter_inside_inv_down_agreed: assert property (
        fsm_agreed[i] && rdi_up && rdi_up_q[1] && !fdi_down[i] |-> agreed[i]
    );
  end

  ////////////////////////
  // Parameter exchange //
  ////////////////////////
  assert_adapter_inside_inv_caps_got: assert property (
    init_caps_got |-> caps_got || !rdi_up);

  assert_adapter_inside_inv_caps_got_bits: assert property (
      init_caps_got && rdi_up |-> init_caps_got_bits == caps_got_bits
  );

  assert_adapter_inside_inv_caps_sent_bits: assert property (
      caps_sent && init_caps_sent && rdi_up |->
        init_caps_sent_bits == caps_sent_bits
  );

endmodule

// Receiver of FDI is closed before FDI goes down, and nothing of the
// previous Link remains when a new one comes up
module link_ends_inv
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic dom_rst,
  input logic [3:0] fdi_sts,
  input logic [3:0] rdi_sts,
  input logic lp_rx_active_sts,

  // In the checker, the state that RDI was in still has to appear on FDI
  input logic down_owed,

  // LinkReset in bit 0, Disabled in bit 1
  input logic [1:0] to_show,
  input logic link_coming,

  input logic [3:0] state,
  input logic [3:0] next_state,
  input logic rx_active_req,
  input logic may_open,
  input logic [2:0] init_state,
  input logic link_ending,
  input logic linkreset_pending,
  input logic disabled_pending,

  // For LinkReset and for Disabled
  input logic [1:0] theirs,
  input logic [1:0] agreed,
  input logic [1:0] rsp_sent,
  input logic [1:0] rsp_left,
  input logic [1:0] rsp_received
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // First states of the block's parameter exchange
  localparam logic [2:0] INIT_IDLE = 3'd0, INIT_WAITS = 3'd1, INIT_ASKS = 3'd2;
  function automatic logic is_down(logic [3:0] s);
    return s inside {STS_L1, STS_L2, STS_LINKRESET, STS_DISABLED};
  endfunction
  wire closed = !rx_active_req && !lp_rx_active_sts;
  wire both_in_reset = rdi_sts == STS_RESET && fdi_sts == STS_RESET;

  always_comb if (!rst) assert_adapter_inside_inv_state_shown: assert (
      fdi_sts == state);

  assert_adapter_inside_inv_closes_first: assert property (
      is_down(next_state) && fdi_sts != next_state |-> closed && !may_open
  );

  assert_adapter_inside_inv_down_closed: assert property (
    is_down(fdi_sts) |-> closed);

  assert_adapter_inside_inv_reset_closed: assert property (
      fdi_sts == STS_RESET &&
      init_state inside {INIT_IDLE, INIT_WAITS, INIT_ASKS} |-> closed
  );

  always_comb if (!rst) assert_adapter_inside_inv_ending: assert (link_ending ==
      down_owed);

  // Cycle of the reset is included, as no step could start from it
  // otherwise
  always_comb begin
    if (!dom_rst && disabled_pending) begin

      assert_adapter_inside_inv_disabled_pending: assert (to_show[1]);
  end
  end

  assert_adapter_inside_inv_init_starts: assert property (
      both_in_reset && !link_ending |->
        init_state inside {INIT_IDLE, INIT_WAITS}
  );
  always_comb begin
    if (!dom_rst && linkreset_pending) begin

      assert_adapter_inside_inv_linkreset_pending: assert (to_show[0]);
  end
  end

  assert_adapter_inside_inv_no_response_left: assert property (
      (both_in_reset && !link_ending) [*3] |-> rsp_sent == '0 && rsp_left == '0
  );

  assert_adapter_inside_inv_no_response_received: assert property (
      (both_in_reset && !link_ending) [*2] |-> rsp_received == '0
  );

  // Except for a state that the remote has requested, which FDI may still have
  // to enter
  assert_adapter_inside_inv_nothing_agreed: assert property (
      link_coming [*2] |-> (agreed & ~theirs) == '0
  );

endmodule

// With one clock a word passes in the cycle in which it arrives, so nothing is
// ever inside and the rules on order and loss need no memory
module data_path_inv (
  input logic clk,
  input logic rst,

  // No word is expected any more
  input logic may_drop,
  input logic in_accepted,
  input logic out_accepted,
  input logic any_held,
  input logic followed
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Word was sent, or the path is shut in the next cycle, as a receiver
  // that begins to close accepts no more words
  assert_adapter_inside_inv_path_through: assert property (
      in_accepted && !may_drop && !out_accepted |=> may_drop
  );
  always_comb begin
    if (!rst && !may_drop) begin

      assert_adapter_inside_inv_path_empty: assert (!any_held && !followed);
  end
  end

endmodule

// Speed and width that FDI keeps while RDI is down, compared with the last
// ones in the checker. RDI never shows Active.PMNAK, as the Adapter never
// requests a power state.
module speed_inv (
  input logic clk,
  input logic rst,
  input logic power_asked,
  input logic rdi_in_pmnak,
  input logic [5:0] last_speed,
  input logic [5:0] block_speed
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Input is sampled at the clock edge after it changes, and so is this
  assert_adapter_inside_inv_no_pmnak: assert property (!rdi_in_pmnak);
  always_comb begin
    if (!rst) begin
      assert_adapter_inside_inv_no_power_requested: assert (!power_asked);

      assert_adapter_inside_inv_speed_kept: assert (last_speed == block_speed);
    end
  end

endmodule

// Words that FDI accepts with `pl_trdy`. Once a Link has ended they are
// dropped. With one clock the drain is never open together with the gate to
// RDI.
module drain_inv
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,

  // Flag of the checker. While FDI is up the flag of the block is the same,
  // a cycle after RDI went down.
  input logic link_over,
  input logic link_was_over,
  input logic link_ending,
  input logic [3:0] fdi_sts,
  input logic [3:0] rdi_sts,
  input logic gate_open,
  input logic drain_open,
  input logic word_taken,
  input logic word_offered,
  input logic word_sent,
  input logic control_clk
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // FDI is in no power state, as every request for one is refused
  wire up = fdi_sts inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN};
  wire down = fdi_sts inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR};
  wire both_open = drain_open && gate_open;

  // FDI shows that the old Link is down before it comes up for a new one. Its
  // state changes with the control clock.
  assert_adapter_inside_inv_down_first: assert property (
      @(posedge control_clk) link_ending && fdi_sts == STS_RESET |=> !up
  );
  always_comb begin
    if (!rst) begin
      assert_adapter_inside_inv_state_known: assert (up || down ||
          fdi_sts == STS_RESET);

      assert_adapter_inside_inv_link_over: assert (!up ||
          link_ending == link_was_over);

      assert_adapter_inside_inv_drain_down: assert (!drain_open || link_over);

      // With separate clocks the gate may still be open briefly as RDI enters
      // LinkError. The overlap rules at the end cover that time.
      assert_adapter_inside_inv_gate_up: assert (!gate_open || !link_was_over ||
          verif_cfg_pkg::SEPARATE != 0 && rdi_sts == STS_LINKERROR);

      // With separate clocks the rules at the end replace this one
      assert_adapter_inside_inv_drain_alone: assert (
        !both_open || verif_cfg_pkg::SEPARATE != 0);

      assert_adapter_inside_inv_drain_passes: assert (
        !(!drain_open && word_taken) || word_offered);
    end
  end

  cover_adapter_inside_inv_drain: cover property (drain_open && word_taken);

  // With separate clocks the drain opens as the gate to RDI shuts, and each
  // signal crosses separately. Both may therefore be open for one edge, and
  // only in LinkError, where an offered word isn't required to stay. The state
  // of RDI changes with the control clock and counts at its next edge.
  if (verif_cfg_pkg::SEPARATE != 0) begin : g_overlap
    logic outside_error;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) outside_error <= 1'b0;
      else if (both_open && rdi_sts != STS_LINKERROR) outside_error <= 1'b1;
    end

    assert_adapter_inside_inv_overlap_in_error: assert property (
        @(posedge control_clk) disable iff (rst) !outside_error
    );

    assert_adapter_inside_inv_overlap_one_edge: assert property (
      both_open |=> !both_open);

    cover_adapter_inside_inv_overlap: cover property (both_open && word_taken);

    cover_adapter_inside_inv_overlap_sent: cover property (
      both_open && word_sent);
  end

endmodule

////////////////////
// FDI input path //
////////////////////
module fdi_arrival_inv
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,

  // Position of the checker in the packet, its first two words, whether it
  // is still good, its end and its header
  input logic [1:0] word,
  input logic [1:0][31:0] held,
  input logic open,
  input logic ends,
  input logic odd,

  // Header was bad and the data is still arriving
  input logic given_up,

  // Packet has ended with a bad header whose opcode isn't defined on FDI
  input logic lost,
  input logic [63:0] header,

  // Position of the block in the packet and its first two words
  input logic [1:0] in_beat,
  input logic [1:0][31:0] in_words,

  // Packet as it leaves the first block, and before the queue
  input logic leaves,
  input packet_t left_packet,
  input logic to_queue,
  input packet_t queue_packet
);

  function automatic logic is_access(logic [4:0] op);
    return is_request(op) || is_dms(op);
  endfunction
  logic ended_q, odd_q, lost_q;
  logic [63:0] header_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {ended_q, odd_q, lost_q, header_q} <= '0;
    else {ended_q, odd_q, lost_q, header_q} <= {ends, odd, lost, header};
  end
  wire packet_t ended_packet = packet_t'(header_q);

  // These hold from the reset of the block on, as a packet may already be in
  // progress in the first clock. FDI carries only requests, unless a header is
  // bad.
  always_comb begin
    if (!rst && !lost_q) begin

      assert_adapter_inside_inv_word: assert (in_beat == word);
  end
  end
  always_comb begin
    if (!rst && word != '0) begin

      assert_adapter_inside_inv_first: assert (in_words[0] == held[0]);
  end
  end
  always_comb begin
    if (!rst && open && word[1]) begin

      assert_adapter_inside_inv_request: assert (is_access(held[0][4:0]));
  end
  end
  always_comb begin
    if (!rst && word > 2'd1) begin

      assert_adapter_inside_inv_second: assert (in_words[1] == held[1]);
  end
  end
  always_comb begin
    if (!rst && ended_q && control_parity_good(ended_packet)) begin

      assert_adapter_inside_inv_ended: assert (
          is_access(opcode(ended_packet)) || odd_q);
  end
  end

  // Packet with a bad header still leaves the first block, after its data if
  // it has some. For the checker it ends at its header, and the header may have
  // any content.
  always_comb begin
    if (!rst && given_up) begin

      assert_adapter_inside_inv_given_up: assert (
          !control_parity_good(packet_t'(held)));
  end
  end
  always_comb begin
    if (!rst && leaves && control_parity_good(left_packet)) begin

      assert_adapter_inside_inv_left: assert (ended_q &&
          left_packet[63:0] == header_q);
  end
  end
  always_comb begin
    if (!rst && leaves && control_parity_good(left_packet)) begin

      assert_adapter_inside_inv_known: assert (is_access(opcode(left_packet)));
  end
  end
  always_comb begin
    if (!rst && to_queue) begin

      assert_adapter_inside_inv_queued: assert (
          is_access(opcode(queue_packet)));
  end
  end

endmodule

// Only the mailbox requests registers of the remote. From there to the port
// each such request has this Adapter as its source and the registers of the
// remote as its destination.
module request_away_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int SLOTS = 32,
  localparam int SLOT_WIDTH = $clog2(SLOTS)
) (
  input logic clk,
  input logic rst,

  // Mailbox sends a request, which waits in the buffer and then in a queue
  input logic sends,
  input packet_t send_packet,
  input logic buffer_empty,
  input packet_t buffer_packet,
  input logic [SLOT_WIDTH-1:0] queue_in,
  input logic [SLOT_WIDTH-1:0] queue_out,
  input logic maybe_full,
  input logic puts,
  input packet_t put_packet,
  input packet_t memory [SLOTS],

  // Packet that the port loads next, and the one that is being sent
  input logic next_valid,
  input packet_t next_packet,
  input logic out_busy,
  input packet_t out_packet
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  function automatic logic is_right(packet_t p);
    return !is_access(opcode(p)) || srcid(p) == ID_ADAPTER &&
      dstid(p) == ID_REMOTE_REQUEST;
  endfunction
  wire full = queue_in == queue_out && maybe_full;
  wire [SLOT_WIDTH:0] count = {full, SLOT_WIDTH'(queue_in - queue_out)};
  logic [SLOTS-1:0] right;
  always_comb begin
    for (int i = 0; i < SLOTS; i++) begin
      right[i] = is_right(memory[i]) ||
        {1'b0, SLOT_WIDTH'(i - queue_out)} >= count;
    end
  end

  assert_adapter_inside_inv_away_sent: assert property (
    sends |-> is_right(send_packet));
  always_comb begin
    if (!rst && !buffer_empty) begin

      assert_adapter_inside_inv_away_buffer: assert (is_right(buffer_packet));
  end
  end

  assert_adapter_inside_inv_away_put: assert property (
    puts |-> is_right(put_packet));
  always_comb if (!rst) assert_adapter_inside_inv_away_queue: assert (&right);
  always_comb begin
    if (!rst && next_valid) begin

      assert_adapter_inside_inv_away_next: assert (is_right(next_packet));
  end
  end
  always_comb begin
    if (!rst && out_busy) begin

      assert_adapter_inside_inv_away_out: assert (is_right(out_packet));
  end
  end

  // None of them is a request with the opcode of another feature
  logic [SLOTS-1:0] plain;
  always_comb begin
    for (int i = 0; i < SLOTS; i++) begin
      plain[i] = !is_dms(opcode(memory[i])) ||
        {1'b0, SLOT_WIDTH'(i - queue_out)} >= count;
    end
  end

  assert_adapter_inside_inv_plain_sent: assert property (
      sends |-> !is_dms(opcode(send_packet))
  );
  always_comb begin
    if (!rst && !buffer_empty) begin

      assert_adapter_inside_inv_plain_buffer: assert (
          !is_dms(opcode(buffer_packet)));
  end
  end

  assert_adapter_inside_inv_plain_put: assert property (
      puts |-> !is_dms(opcode(put_packet))
  );
  always_comb if (!rst) assert_adapter_inside_inv_plain_queue: assert (&plain);
  always_comb begin
    if (!rst && next_valid) begin

      assert_adapter_inside_inv_plain_next: assert (
          !is_dms(opcode(next_packet)));
  end
  end
  always_comb begin
    if (!rst && out_busy) begin

      assert_adapter_inside_inv_plain_out: assert (!is_dms(opcode(out_packet)));
  end
  end

endmodule

// Tag of a request to the remote is in use from its commit until its
// completion has arrived. The checker follows one tag at the pins, and the
// mailbox is notified of both ends two clocks later.
module mailbox_tags_inv
  import sideband_packet_pkg::*;
#(
  localparam int TAGS = 32,

  // Clocks from the last word on `lp_cfg` until the mailbox is notified, and
  // the words of the longest completion
  localparam int HEARS_AFTER = 2, MOST_WORDS = 4,
  localparam int KEPT = HEARS_AFTER + MOST_WORDS - 1
) (
  input logic clk,
  input logic rst,
  input logic [4:0] watched,

  // At the pins
  input logic leaves,

  // Packet that started last belongs to a Link that has ended since then
  input logic cut_off,
  input logic [1:0] tx_word,
  input packet_t tx_held,
  input packet_t tx_packet,
  input logic rx_starts,
  input logic [1:0] rx_word,
  input logic rx_closes,
  input packet_t rx_packet,
  input logic tag_open,
  input logic after_open,

  // RDI is in Active or Retrain, or in a state that ends the Link, and the time
  // that it has been in RESET, up to a limit
  input logic rdi_up,
  input logic link_gone,
  input logic [31:0] reset_cycles,

  // Last word at the port, and one and two clocks later
  input logic [HEARS_AFTER:0] left_valid,
  input logic [63:0] left_header[HEARS_AFTER+1],

  // Complete packet, one and two clocks after its last word
  input logic [HEARS_AFTER:1] came_valid,
  input packet_t came_packet [HEARS_AFTER:1],

  // Flags of the mailbox, and the tags that left in the last clocks
  input logic [TAGS-1:0] open_tags,
  input logic [TAGS-1:0] tags_out,
  input logic [MOST_WORDS-2:0] gone_valid,
  input logic [4:0] gone_tag[MOST_WORDS-1],
  input logic completes,
  input logic [TAGS-1:0] completed,

  // Request between the mailbox and the port
  input logic in_buffer,
  input packet_t buffer_packet,
  input logic in_queue,
  input packet_t queue_packet,
  input logic commits,
  input packet_t commit_packet,
  input logic starting,
  input logic out_busy,
  input logic tx_starts,
  input logic [4:0] start_tag,
  input packet_t out_packet
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Clocks since the watched request left, and since an answer for it
  // arrived
  wire leaves_mine = leaves && tag(tx_packet) == watched;
  wire answers_mine = rx_closes && tag(rx_packet) == watched;
  wire counts_mine = answers_mine && after_open;
  logic [KEPT:1] mine_ago;
  logic [HEARS_AFTER:1] answer_ago, counted_ago, heard_ago, long_ago;
  logic left_since;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {mine_ago, answer_ago, counted_ago, heard_ago, long_ago, left_since} <=
        '0;
    end else begin
      mine_ago <= {mine_ago[KEPT-1:1], leaves_mine};
      answer_ago <= {answer_ago[1], answers_mine};
      counted_ago <= {counted_ago[1], counts_mine};
      heard_ago <= {heard_ago[1], counts_mine && rdi_up};
      long_ago <= {long_ago[1], has_data(opcode(rx_packet))};
      left_since <= leaves_mine || left_since && !rx_starts;
    end
  end

  // Only requests to the remote are sent, and no packets with the request
  // opcode of another feature
  assert_adapter_inside_inv_tag_kind: assert property (
      leaves |-> is_request(opcode(tx_packet)) && dstid(tx_packet)[2]
  );

  // Delay of two clocks in each direction
  assert_adapter_inside_inv_tag_leaves: assert property (
      leaves |-> left_valid[0] && left_header[0][26:22] == tag(tx_packet) &&
        left_header[0][4:0] == opcode(tx_packet)
  );

  assert_adapter_inside_inv_tag_left: assert property (
      left_valid[0] && is_register_request(left_header[0][4:0]) &&
        left_header[0][26:22] == watched |-> leaves_mine
  );
  for (genvar i = 1; i <= HEARS_AFTER; i++) begin : g_way
    assert_adapter_inside_inv_tag_receives: assert property (
        mine_ago[i] == (left_valid[i] && left_header[i][26:22] == watched &&
          is_register_request(left_header[i][4:0]))
    );

    assert_adapter_inside_inv_tag_comes: assert property (
        came_valid[i] && closes_tag(came_packet[i]) &&
          tag(came_packet[i]) == watched |->
            answer_ago[i] && long_ago[i] == has_data(opcode(came_packet[i]))
    );

    // Opposite direction for an answer that counts, so none of those is
    // missed as long as RDI is up
    assert_adapter_inside_inv_tag_received: assert property (
        heard_ago[i] |-> came_valid[i] && closes_tag(came_packet[i]) &&
          tag(came_packet[i]) == watched
    );
  end

  assert_adapter_inside_inv_tag_freed: assert property (
      heard_ago[HEARS_AFTER] |-> completes && completed[watched]
  );

  // Flags of the mailbox compared with the watched tag. The flag of the
  // mailbox for a tag stays high longer, also for an answer that hasn't reached
  // the mailbox yet. RDI may go down within a packet, but never long enough for
  // the next Link to begin during that packet.
  wire link_there = rdi_up || link_gone && reset_cycles == '0;

  assert_adapter_inside_inv_tag_begins: assert property (
    tx_starts |-> rdi_up || link_gone);

  assert_adapter_inside_inv_tag_cut: assert property (
      tx_word != '0 && is_request(opcode(tx_held)) && !cut_off |-> link_there
  );

  assert_adapter_inside_inv_tag_link: assert property (tag_open |-> link_there);

  assert_adapter_inside_inv_tag_reset: assert property (
      rx_word != '0 && after_open |-> reset_cycles <= 32'(rx_word)
  );

  assert_adapter_inside_inv_tag_apart: assert property (
    !(rx_closes && answer_ago[1]));
  wire still_held = tag_open || |counted_ago || |mine_ago[HEARS_AFTER:1] ||
    rx_word != '0 && after_open;
  wire starts_mine = starting && tag(out_packet) == watched;

  assert_adapter_inside_inv_tag_gap: assert property (
    mine_ago[1] |-> tx_word == '0);

  // Parts depend on each other, so they are one property
  assert_adapter_inside_inv_tag_held: assert property (
      (!still_held || open_tags[watched]) &&
      (!tags_out[watched] || open_tags[watched]) &&
      (mine_ago[HEARS_AFTER:1] == '0 || !tags_out[watched]) &&
      (!starts_mine || open_tags[watched] && !tags_out[watched] &&
        !still_held)
  );

  assert_adapter_inside_inv_tag_out_known: assert property (
      tag_open |-> tags_out[watched] || |mine_ago[HEARS_AFTER:1]
  );
  for (genvar i = 0; i < MOST_WORDS - 1; i++) begin : g_gone
    assert_adapter_inside_inv_tag_gone: assert property (
        mine_ago[HEARS_AFTER+1+i] && tag_open |->
          gone_valid[i] && gone_tag[i] == watched
    );
  end

  // For a request that left after the first word of a packet, the words of that
  // packet show how long ago that was
  assert_adapter_inside_inv_tag_since: assert property (
      rx_word != '0 && tag_open && !after_open |-> left_since
  );

  assert_adapter_inside_inv_tag_since_words: assert property (
      rx_word != '0 && left_since |->
        mine_ago[1] || rx_word > 2'd1 && mine_ago[2] ||
        rx_word > 2'd2 && mine_ago[3]
  );

  assert_adapter_inside_inv_tag_passed_over: assert property (
      answer_ago[1] && !counted_ago[1] && tag_open |->
        |mine_ago[2:1] || long_ago[1] && |mine_ago[4:3]
  );

  assert_adapter_inside_inv_tag_passed_over_later: assert property (
      answer_ago[2] && !counted_ago[2] && tag_open |->
        |mine_ago[3:1] || long_ago[2] && |mine_ago[5:4]
  );

  assert_adapter_inside_inv_tag_counted: assert property (
    |counted_ago |-> !tag_open);

  assert_adapter_inside_inv_tag_completed: assert property (
      completes && completed[watched] |-> answer_ago[2] && !tag_open
  );

  // Until then no other request can use the tag
  assert_adapter_inside_inv_tag_buffer: assert property (
      in_buffer |-> !open_tags[tag(buffer_packet)]
  );

  assert_adapter_inside_inv_tag_queue: assert property (
      in_queue |-> !open_tags[tag(queue_packet)]
  );

  assert_adapter_inside_inv_tag_commit: assert property (
      commits |-> !open_tags[tag(commit_packet)]
  );

  assert_adapter_inside_inv_tag_own: assert property (
      starting |-> out_busy && is_request(opcode(out_packet))
  );

  assert_adapter_inside_inv_tag_start: assert property (
      tx_starts |-> starting && start_tag == tag(out_packet)
  );

  assert_adapter_inside_inv_tag_midway: assert property (
      tx_word != '0 && is_register_request(opcode(tx_held)) |->
        starting && tag(tx_held) == tag(out_packet)
  );

  assert_adapter_inside_inv_tag_whole: assert property (
      leaves |-> starting && tag(tx_packet) == tag(out_packet)
  );

  // The same for all tags at once. The tag of a request is open from its
  // commit, and is marked as sent two clocks after the last word.
  function automatic logic asks(logic [63:0] header);
    return is_register_request(header[4:0]);
  endfunction

  assert_adapter_inside_inv_tag_any_left: assert property (
      left_valid[0] && asks(left_header[0]) |->
        leaves && left_header[0][26:22] == tag(tx_packet)
  );

  assert_adapter_inside_inv_tag_one_left: assert property (
      !(left_valid[0] && left_valid[1])
  );
  localparam int ALL_FACTS = 5;
  logic [HEARS_AFTER:1] word_pending, not_ours;
  always_comb begin
    for (int i = 1; i <= HEARS_AFTER; i++) begin
      word_pending[i] = !(left_valid[i] && asks(left_header[i])) ||
        open_tags[left_header[i][26:22]] && !tags_out[left_header[i][26:22]];
      not_ours[i] = !(left_valid[i] && asks(left_header[i]) &&
        left_header[i][26:22] == tag(out_packet));
    end
  end
  wire [ALL_FACTS-1:0] all_right = {
    (tags_out & ~open_tags) == '0, word_pending,
    !starting || open_tags[tag(out_packet)] && !tags_out[tag(out_packet)] &&
      &not_ours,
    !(left_valid[1] && left_valid[2])};
  for (genvar i = 0; i < ALL_FACTS; i++) begin : g_all
    assert_adapter_inside_inv_tag_all_stay: assert property (
      &all_right |=> all_right[i]);

    assert_adapter_inside_inv_tag_all: assert property (all_right[i]);
  end

endmodule

// Proof helpers from the answer on the pins to the end of an access in the
// mailbox. A success needs the one completion that closed the tag, without any
// error.
module mailbox_answer_inv
  import sideband_packet_pkg::*;
#(
  localparam int TAGS = 32, HEARS_AFTER = 2
) (
  input logic clk,
  input logic rst,

  // Request of the checker, as long as it waits, and its state
  input logic waits,
  input logic left,
  input logic closed,

  // Any answer for the request, and one that ends it
  input logic heard,
  input logic answers,
  input logic answered,
  input packet_t answer,
  input packet_t meant,
  input logic [63:0] my_header,
  input logic [4:0] my_tag,
  input logic tag_open,
  input logic after_open,
  input logic after_left,
  input logic rx_midway,
  input logic rdi_up,
  input logic rdi_active,

  // Flags of the checker for a Link that has ended, for the request that
  // waits and for the packet that is being sent. The first word of that packet
  // was sent.
  input logic bus_lost,
  input logic cut_off,
  input logic tx_midway,
  input logic [4:0] tracked_tag,

  // Request with the watched byte enables was accepted, or tracking hasn't
  // begun
  input logic taken,
  input logic shared,
  input logic [3:0] watched_enables,

  // Local request between the mailbox and `lp_cfg`, and the one that is being
  // sent
  input logic fires,
  input packet_t fire_packet,
  input logic on_path,
  input packet_t path_packet,
  input logic commits,
  input packet_t commit_packet,
  input logic starting,
  input packet_t out_packet,
  input logic leaves,
  input packet_t tx_packet,

  // Completion that closes the watched tag, and one that did so one and two
  // clocks ago while RDI was up
  input logic counts,
  input logic [HEARS_AFTER:1] heard_ago,
  input logic rx_done,
  input packet_t rx_packet,

  // State of the mailbox, which is 3 with the request sent and 4 with the
  // answer held
  input logic [2:0] state,
  input logic canceled,
  input logic [4:0] its_opcode,
  input logic [7:0] its_enables,
  input logic [23:0] its_address,
  input logic [63:0] its_data,
  input logic [4:0] its_tag,
  input logic [63:0] its_header,
  input logic [63:0] next_header,
  input logic [TAGS-1:0] open_tags,
  input logic arrived,
  input packet_t arrived_packet,
  input logic fits,
  input logic success,
  input logic [1:0] its_status,

  // Request with the watched byte enables is still between the mailbox and
  // `lp_cfg`, or the mailbox waits for its answer
  output logic alike_inside
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [2:0] IDLE = 3'd0, ADAPTER_REQUESTS_TRDY = 3'd1,
      WAITS = 3'd2, OUT = 3'd3,
    HELD = 3'd4;
  localparam logic [1:0] MAILBOX_SUCCESS = 2'b11;

  // Mailbox receives the header without the parity bits
  localparam int HEADER_BITS = 62;

  assert_adapter_inside_inv_local_there: assert property (
      waits |-> state inside {[3'd1:HELD]} && !canceled
  );

  assert_adapter_inside_inv_local_same: assert property (
      waits && state != HELD |-> its_opcode == opcode(meant) &&
        its_enables == byte_enables(meant) && its_address == address(meant)
  );

  // Each stage of the request path passes on the header unchanged
  function automatic logic alike(packet_t p);
    return p[17:14] == watched_enables;
  endfunction
  function automatic logic same_header(logic [63:0] a, logic [63:0] b);
    return a[HEADER_BITS-1:0] == b[HEADER_BITS-1:0];
  endfunction
  wire its_alike = its_enables[3:0] == watched_enables;
  assign alike_inside = state inside {ADAPTER_REQUESTS_TRDY, WAITS, OUT} &&
      its_alike ||
    on_path && alike(path_packet) || starting && alike(out_packet);

  assert_adapter_inside_inv_local_fires: assert property (
    fires |-> state == ADAPTER_REQUESTS_TRDY && !on_path);

  assert_adapter_inside_inv_local_built: assert property (
      fires |-> same_header(fire_packet[63:0], next_header) &&
        fire_packet[17:14] == its_enables[3:0]
  );

  assert_adapter_inside_inv_local_carried: assert property (
      1'b1 |=> !on_path || ($past(fires) ?
        same_header(path_packet[63:0], $past(fire_packet[63:0])) :
        $past(on_path) &&
          same_header(path_packet[63:0], $past(path_packet[63:0])))
  );

  assert_adapter_inside_inv_local_committed: assert property (
      commits |-> on_path &&
        same_header(commit_packet[63:0], path_packet[63:0])
  );

  assert_adapter_inside_inv_local_sent: assert property (
      1'b1 |=> !starting || ($past(commits) ?
        same_header(out_packet[63:0], $past(commit_packet[63:0])) :
        $past(starting) &&
          same_header(out_packet[63:0], $past(out_packet[63:0])))
  );

  assert_adapter_inside_inv_local_whole: assert property (
      leaves |-> starting && same_header(tx_packet[63:0], out_packet[63:0])
  );

  // Mailbox stores the header of the request that was sent, and until then
  // its source fields stay constant
  assert_adapter_inside_inv_local_waits: assert property (
      state == WAITS ##1 state == WAITS |->
        same_header(next_header, $past(next_header))
  );

  assert_adapter_inside_inv_local_moved: assert property (
      commits && state == WAITS |=> state != WAITS &&
        (state != OUT || same_header(its_header, $past(next_header)))
  );

  assert_adapter_inside_inv_local_stands: assert property (
      state == OUT ##1 state == OUT |-> $stable(its_header) && $stable(its_tag)
  );

  // First request with these enables is the watched one, so no other can be
  // in flight before it has left. A timeout or the end of the Link may end its
  // access before that. The facts depend on each other, so each one is proven
  // for one step from any state.
  localparam int WAY_FACTS = 11;
  wire [WAY_FACTS-1:0] way_right = {
    // Until its last word has left, it is the request that is being sent
    !(waits && !left && state == OUT) || starting && its_alike &&
      same_header(out_packet[63:0], its_header) &&
      its_header[26:22] == its_tag && its_header[17:14] == its_enables[3:0],
    !(state inside {ADAPTER_REQUESTS_TRDY, WAITS, OUT} && its_alike) || taken,
    !(on_path && alike(path_packet)) ||
      taken && (!waits || !left && state inside {WAITS, HELD}),
    !(on_path && alike(path_packet) && waits) || state == HELD ||
      same_header(path_packet[63:0], next_header),
    !(starting && alike(out_packet)) ||
      taken && (!waits || !left && state inside {OUT, HELD}),
    !(starting && alike(out_packet) && waits) || state == HELD ||
      same_header(out_packet[63:0], its_header),
    !(waits && left) || state inside {OUT, HELD},
    !(waits && left && state == OUT) ||
      its_tag == my_tag && same_header(its_header, my_header),
    (!left || taken) && (!waits || taken && state != IDLE),

    // Of two requests with the same enables neither is watched
    !(state inside {ADAPTER_REQUESTS_TRDY, WAITS} && its_alike && starting &&
      alike(out_packet)) || shared,
    !(on_path && alike(path_packet) && starting && alike(out_packet)) ||
      shared};
  for (genvar i = 0; i < WAY_FACTS; i++) begin : g_way
    assert_adapter_inside_inv_local_way_stays: assert property (
      &way_right |=> way_right[i]);

    assert_adapter_inside_inv_local_way: assert property (way_right[i]);
  end

  // Tag of the request is open from its last word until it is closed or the
  // Link ends, and for a packet that has started both sides have the same
  // state. The two rules depend on each other.
  logic lost;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) lost <= 1'b0;
    else lost <= waits && (lost || !rdi_up);
  end

  assert_adapter_inside_inv_local_lost: assert property (
    waits && bus_lost |-> lost);

  assert_adapter_inside_inv_local_cut: assert property (
      waits && starting && alike(out_packet) && tx_midway && cut_off |-> lost
  );

  // Tag was open when a packet started, and until that packet is complete
  // only the end of the Link closes it
  assert_adapter_inside_inv_local_midway: assert property (
      rx_midway && after_open && !tag_open |-> !rdi_active
  );

  // No answer counts before the request has left, and it is the last request
  // inside
  assert_adapter_inside_inv_local_early: assert property (
    !left |-> !closed && !after_left);

  assert_adapter_inside_inv_local_alone: assert property (
      waits && left |-> !starting && !on_path
  );

  assert_adapter_inside_inv_local_last: assert property (
      waits && starting && alike(out_packet) && state inside {OUT, HELD} |->
        !on_path
  );

  // Packet that started while an older request had the tag can't close it
  assert_adapter_inside_inv_local_tag_free: assert property (
      starting && tx_midway && out_packet[26:22] == tracked_tag |->
        !tag_open && !(rx_midway && after_open)
  );

  assert_adapter_inside_inv_local_open: assert property (
      waits && left && !lost |-> tag_open == !closed
  );

  assert_adapter_inside_inv_local_after: assert property (
      waits && left && !lost && !closed && rx_midway |->
        after_open == after_left
  );

  // Mailbox clears the tag two clocks after the pins
  logic [HEARS_AFTER:1] closed_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) closed_ago <= '0;
    else closed_ago <= {closed_ago[1], closed};
  end

  // Mailbox ends the access after the last answer that arrived while RDI
  // was up
  logic [HEARS_AFTER:1] lost_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) lost_ago <= '0;
    else lost_ago <= {lost_ago[1] && waits, lost && waits};
  end

  assert_adapter_inside_inv_local_stood: assert property (
      waits && state == OUT |-> !lost_ago[HEARS_AFTER]
  );

  assert_adapter_inside_inv_local_received: assert property (
      waits && left && !lost && closed && !closed_ago[1] |-> heard_ago[1]
  );

  assert_adapter_inside_inv_local_received_later: assert property (
      waits && left && !lost_ago[1] && closed_ago[1] && !closed_ago[2] |->
        heard_ago[2]
  );

  assert_adapter_inside_inv_local_dropped: assert property (
      waits && left && !lost_ago[HEARS_AFTER] && closed_ago[HEARS_AFTER] |->
        !open_tags[my_tag]
  );

  logic [HEARS_AFTER:1] done_ago, answers_ago, mine_ago;
  packet_t [HEARS_AFTER:1] packet_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {done_ago, answers_ago, mine_ago, packet_ago} <= '0;
    end else begin
      mine_ago <= {mine_ago[1], heard};
      done_ago <= {done_ago[1], rx_done};
      answers_ago <= {answers_ago[1], answers};
      packet_ago <= {packet_ago[1], rx_packet};
    end
  end

  assert_adapter_inside_inv_local_arrives: assert property (
      arrived |-> done_ago[HEARS_AFTER] &&
        arrived_packet == packet_ago[HEARS_AFTER]
  );

  // Answer that the mailbox accepts for this request has closed the tag at
  // that moment
  assert_adapter_inside_inv_local_matches: assert property (
      waits && state == OUT && fits |-> left && arrived
  );

  assert_adapter_inside_inv_local_counted: assert property (
      waits && state == OUT && fits && success |->
        heard_ago[HEARS_AFTER]
  );

  // Mailbox compares an answer with its own fields, and the header has the
  // same values. In a short request the upper byte enables don't count.
  function automatic logic is_short(opcode_t op);
    return op inside {OP_MEM_READ_32, OP_MEM_WRITE_32, OP_CFG_READ_32,
                      OP_CFG_WRITE_32};
  endfunction
  function automatic logic same_fields(logic [63:0] header);
    return header[4:0] == its_opcode && header[17:14] == its_enables[3:0] &&
      (is_short(its_opcode) || header[21:18] == its_enables[7:4]);
  endfunction

  assert_adapter_inside_inv_local_fields_next: assert property (
      state inside {ADAPTER_REQUESTS_TRDY, WAITS} |-> same_fields(next_header)
  );

  assert_adapter_inside_inv_local_fields_out: assert property (
      state == OUT |-> same_fields(its_header)
  );

  assert_adapter_inside_inv_local_fields: assert property (
      waits && left && state == OUT |-> same_fields(my_header)
  );

  // Completion that closes the tag of the request while RDI is up is for that
  // request
  assert_adapter_inside_inv_local_counts: assert property (
      waits && left && !lost && counts && rdi_up |-> heard
  );
  for (genvar i = 1; i <= HEARS_AFTER; i++) begin : g_ago
    assert_adapter_inside_inv_local_for_it: assert property (
        waits && left && state == OUT && heard_ago[i] |-> mine_ago[i]
    );
  end

  // Conditions for a clean success, used for the values in the mailbox and
  // for those on the pins
  function automatic logic is_clean(packet_t p, logic [63:0] header);
    logic [7:0] odd;
    odd = byte_enables(p) ^ header[21:14];
    return status(p) == STATUS_SUCCESS &&
      opcode(p) == (has_data(header[4:0]) ? OP_COMPLETION :
        is_short(header[4:0]) ? OP_COMPLETION_32 : OP_COMPLETION_64) &&
      odd[3:0] == '0 && (is_short(header[4:0]) || odd[7:4] == '0) &&
      srcid(p) inside {ID_ADAPTER, ID_PHY} &&
      !(poison(p) && has_data(opcode(p)));
  endfunction

  assert_adapter_inside_inv_local_hit: assert property (
      waits && state == OUT && fits && success |-> mine_ago[HEARS_AFTER]
  );

  assert_adapter_inside_inv_local_hit_clean: assert property (
      waits && state == OUT && fits && success |->
        is_clean(arrived_packet, my_header)
  );
  for (genvar i = 1; i <= HEARS_AFTER; i++) begin : g_clean
    assert_adapter_inside_inv_local_clean_ago: assert property (
        waits && mine_ago[i] && is_clean(packet_ago[i], my_header) |->
          answers_ago[i]
    );
  end

  assert_adapter_inside_inv_local_clean: assert property (
      waits && state == OUT && fits && success |->
        answers_ago[HEARS_AFTER] && status(arrived_packet) == STATUS_SUCCESS
  );

  assert_adapter_inside_inv_local_kept: assert property (
      waits && answers_ago[HEARS_AFTER] |->
        answered && answer == packet_ago[HEARS_AFTER]
  );

  assert_adapter_inside_inv_local_success: assert property (
      waits && state == HELD && its_status == MAILBOX_SUCCESS |->
        answered && status(answer) == STATUS_SUCCESS
  );

endmodule

// Completions of the Adapter carry the correct status, from the mailbox to
// the pins
module answer_status_inv
  import sideband_packet_pkg::*;
#(
  parameter int SLOTS = 32,
  localparam int SLOT_WIDTH = $clog2(SLOTS)
) (
  input logic clk,
  input logic rst,

  // The four contexts of the mailbox, and which of them have their answer
  input logic [3:0] ready,
  input logic [3:0][2:0] its_status,
  input logic sends,
  input packet_t packet,
  input logic buffer_empty,
  input packet_t buffer_packet,

  // Queue of the completions
  input logic [SLOT_WIDTH-1:0] queue_in,
  input logic [SLOT_WIDTH-1:0] queue_out,
  input logic maybe_full,
  input packet_t memory [SLOTS],
  input logic next_valid,
  input packet_t next_packet,
  input logic out_busy,
  input packet_t out_packet
);

  function automatic logic says_it(packet_t p);
    return !is_completion(opcode(p)) || is_final_status(p);
  endfunction
  wire [SLOT_WIDTH:0] count = {queue_in == queue_out && maybe_full,
    SLOT_WIDTH'(queue_in - queue_out)};
  logic [SLOTS-1:0] slot_says_it;
  always_comb begin
    for (int i = 0; i < SLOTS; i++) begin
      slot_says_it[i] = says_it(memory[i]) ||
        {1'b0, SLOT_WIDTH'(i - queue_out)} >= count;
    end
  end

  for (genvar i = 0; i < 4; i++) begin : g_context
    always_comb begin
      if (!rst && ready[i]) begin

        assert_adapter_inside_inv_status_context: assert (
            its_status[i] inside {STATUS_SUCCESS,
          STATUS_UNSUPPORTED, STATUS_ABORT});
    end
    end
  end
  always_comb begin
    if (!rst && sends) begin

      assert_adapter_inside_inv_status_sent: assert (says_it(packet));
  end
  end
  always_comb begin
    if (!rst && !buffer_empty) begin

      assert_adapter_inside_inv_status_buffer: assert (says_it(buffer_packet));
  end
  end
  always_comb if (!rst) assert_adapter_inside_inv_status_queue: assert (
      &slot_says_it);
  always_comb begin
    if (!rst && next_valid) begin

      assert_adapter_inside_inv_status_next: assert (says_it(next_packet));
  end
  end
  always_comb begin
    if (!rst && out_busy) begin

      assert_adapter_inside_inv_status_out: assert (says_it(out_packet));
  end
  end

endmodule

// Proof helpers that the credit of a request is returned before its answer is
// sent. The open requests are at least the ones still inside and the one that
// is arriving. All requests that have left their queue have their credit,
// except for one at most.
module answer_credit_inv #(
  localparam int WIDTH = 8
) (
  input logic clk,
  input logic rst,
  input logic awake,

  // The two counts of the checker
  input logic [WIDTH-1:0] owed,
  input logic [WIDTH-1:0] open,

  // Requests of any kind without their credit, in their queue, just arrived and
  // arriving
  input logic [WIDTH-1:0] unpaid,
  input logic [WIDTH-1:0] queued,
  input logic arrived,
  input logic arrived_good,
  input logic packet_in_progress,

  // After their queue, before the mailbox, in it, and as answers that are being
  // sent
  input logic [1:0] in_shared,
  input logic [3:0] contexts,
  input logic [WIDTH-1:0] word_pending,
  input logic completion_starts,
  input logic request_completed,
  input logic [WIDTH-1:0] unanswered
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  typedef logic [WIDTH-1:0] sum_t;
  wire [WIDTH-1:0] behind = sum_t'($countones(in_shared)) +
    sum_t'($countones(contexts)) + word_pending;

  assert_adapter_inside_inv_paid_same: assert property (
    owed == unpaid + sum_t'(packet_in_progress));

  assert_adapter_inside_inv_paid_good: assert property (
    arrived_good |-> arrived);

  assert_adapter_inside_inv_paid_ends: assert property (
    request_completed |-> unanswered != '0);

  // No request is answered before the wake request is acknowledged
  assert_adapter_inside_inv_paid_awake: assert property (
    !awake |-> word_pending == '0);

  assert_adapter_inside_inv_paid_starts: assert property (
    completion_starts |-> word_pending != '0);

  assert_adapter_inside_inv_paid_context: assert property (
      contexts != '0 |-> awake && $past(awake) && $past(awake, 2)
  );

  assert_adapter_inside_inv_paid_inside: assert property (
      queued + sum_t'(arrived) + sum_t'(packet_in_progress) + behind <= open
  );

  assert_adapter_inside_inv_paid_open: assert property (
    unpaid + sum_t'(packet_in_progress) <= open);

  assert_adapter_inside_inv_paid_but_one: assert property (
      $past(awake) |->
          unpaid + sum_t'(packet_in_progress) + behind <= open + 1'b1
  );

endmodule

// Proof helpers for the exit from a down state once the Protocol Layer requests
// Active, which uses the flags of the block
module down_exit_inv
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_sts,
  input logic [3:0] rdi_req,
  input logic rdi_linkerror,
  input logic [3:0] fdi_sts,
  input logic [3:0] fdi_req,
  input logic fdi_linkerror,
  input logic fdi_rx_req,
  input logic fdi_rx_sts,
  input logic fdi_stallreq,
  input logic fdi_stallack,

  // In the checker, the request of the Protocol Layer is active, and the time
  // that both have been in LinkError
  input logic asks,
  input logic start_given,
  input logic both_in_error,
  input logic error_served,
  input logic [31:0] error_age,
  input logic error_stands,

  // Block has to end something else first
  input logic ends_first,
  input logic [2:0] init_state,
  input logic init_asks,

  // State of the block, its count of the time in LinkError and what it has
  // sampled of LinkError on RDI
  input logic [3:0] state,
  input logic [7:0] error_count,
  input logic saw_error,
  input logic error_held,
  input logic recovery_ready,

  // Sources that may request LinkError again
  input logic error_wanted,
  input logic sideband_wants,
  input logic exchange_wants,
  input logic stall_wanted,
  input logic stall_idle,
  input logic stall_timed_out
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire rx_shut = !fdi_rx_req && !fdi_rx_sts;

  assert_adapter_inside_inv_exit_wants: assert property (
      start_given && fdi_sts == STS_RESET && rx_shut && $stable(rdi_sts) &&
      !ends_first |-> init_state != '0 || init_asks || $past(asks)
  );

  // Block starts its count of the stay a cycle after the checker
  assert_adapter_inside_inv_exit_age: assert property (
      error_age != '0 && state == STS_LINKERROR |->
        32'(error_count) + 1 >= error_age
  );

  assert_adapter_inside_inv_exit_served: assert property (
      error_served && both_in_error |-> error_count == '1
  );

  assert_adapter_inside_inv_exit_saw: assert property (
    both_in_error [*2] |-> saw_error);

  assert_adapter_inside_inv_exit_held: assert property (
      (both_in_error && !fdi_linkerror && !error_wanted) [*2] |-> !error_held
  );
  wire no_stall = both_in_error && !fdi_stallreq && !fdi_stallack;

  assert_adapter_inside_inv_exit_no_stall: assert property (
    no_stall [*2] |-> !stall_wanted);

  assert_adapter_inside_inv_exit_stall_idle: assert property (
    no_stall [*2] |-> stall_idle);

  assert_adapter_inside_inv_exit_stall_time: assert property (
      no_stall [*2] |-> !stall_timed_out
  );

  assert_adapter_inside_inv_exit_sideband: assert property (
      error_served && both_in_error |-> !sideband_wants
  );

  assert_adapter_inside_inv_exit_exchange: assert property (
      error_served && both_in_error |-> !exchange_wants
  );
  wire may_leave = error_served && no_stall && fdi_req == REQ_ACTIVE &&
    !fdi_linkerror && !error_stands && rx_shut && !error_wanted;

  assert_adapter_inside_inv_exit_ready: assert property (
    may_leave [*2] |-> recovery_ready);

  assert_adapter_inside_inv_exit_requests: assert property (
      may_leave [*4] |-> rdi_req == REQ_ACTIVE && !rdi_linkerror
  );

endmodule

// Mailbox holds its timer from the start of a request until its last word
// was sent. A timer that is held forever would keep software waiting, so the
// words have to follow whatever RDI does.
module mailbox_timer_inv #(
  // The most words of a request, and the flops from there to the pins and back
  // to the mailbox
  parameter int WORDS = 4,
  parameter int FLOPS = 4,

  // Checker restarts a time this many clocks after a Stall is complete on
  // the pins, and the mailbox has received it by the clock before HEARS
  parameter int STALL_SEEN = 6,
  parameter int HEARS = 3,
  localparam int HELD_MOST = WORDS + FLOPS
) (
  input logic clk,
  input logic rst,

  // State of the mailbox, which is 3 once the request has started
  input logic [2:0] state,
  input logic handed_over,
  input logic held,
  input logic [23:0] timer,
  input logic [4:0] its_tag,

  // Local request between the mailbox and the port, and at the port
  input logic on_path,
  input logic [4:0] path_tag,
  input logic starting,
  input logic [1:0] out_beat,
  input logic [4:0] out_tag,

  // Last word of a local request is on the pins
  input logic leaves,

  // Request of the checker waits for its answer, has left, and its age
  // since then. `stall_ago` has one bit for each clock since a Stall for it.
  input logic waits,
  input logic left,
  input logic [24:0] left_age,
  input logic [STALL_SEEN-1:0] stall_ago
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int WIDTH = $clog2(HELD_MOST + 2);
  logic [WIDTH-1:0] held_for, inside_for;
  logic is_inside;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {held_for, inside_for, is_inside} <= '0;
    end else begin
      if (!held) held_for <= '0;
      else if (held_for != '1) held_for <= held_for + 1'b1;
      is_inside <= handed_over || is_inside && !leaves;
      if (!is_inside || leaves) inside_for <= '0;
      else if (inside_for != '1) inside_for <= inside_for + 1'b1;
    end
  end

  // One word is sent in each clock, and the mailbox is notified of the last one
  // two clocks later
  logic [2:1] left_ago_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) left_ago_q <= '0;
    else left_ago_q <= {left_ago_q[1], leaves};
  end

  assert_adapter_inside_inv_timer_inside: assert property (
      is_inside |-> starting && inside_for == WIDTH'(out_beat)
  );

  assert_adapter_inside_inv_timer_path_tag: assert property (
      state == 3'd2 && on_path |-> path_tag == its_tag
  );

  assert_adapter_inside_inv_timer_out_tag: assert property (
      state == 3'd3 && starting |-> out_tag == its_tag
  );

  assert_adapter_inside_inv_timer_out: assert property (held |-> state == 3'd3);

  assert_adapter_inside_inv_timer_receives: assert property (
      held |-> is_inside || |left_ago_q
  );

  assert_adapter_inside_inv_timer_held_for: assert property (
      held |-> held_for <= (is_inside ? inside_for :
        left_ago_q[1] ? WIDTH'(WORDS) : WIDTH'(WORDS + 1))
  );

  // All words are sent within this many clocks, also in a Retrain or a Stall,
  // and as RDI goes down
  assert_adapter_inside_inv_handed_over_leaves: assert property (
      inside_for < WIDTH'(HELD_MOST)
  );

  assert_adapter_inside_inv_timer_let_go: assert property (
    held_for <= WIDTH'(HELD_MOST));

  assert_adapter_inside_inv_timer_held_at_0: assert property (
      held && state == 3'd3 |-> timer == '0
  );

  cover_adapter_inside_inv_timer_held: cover property (held && state == 3'd3);

  // Timer is therefore never ahead of the time since the request has left
  assert_adapter_inside_inv_timer_waits: assert property (
      waits && !left && state == 3'd3 |-> held
  );
  for (genvar i = HEARS; i < STALL_SEEN; i++) begin : g_stall
    assert_adapter_inside_inv_timer_anew: assert property (
        waits && state == 3'd3 && stall_ago[i] |-> timer <= 24'(i)
    );
  end

  assert_adapter_inside_inv_timer_behind: assert property (
      waits && left && state == 3'd3 |-> timer <= left_age
  );

endmodule

// Every local message has the correct fields from where it is created to the
// pins. Its parity bits are added when it is passed to the port.
module message_form_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int SLOTS = 32
) (
  input logic clk,
  input logic rst,
  input logic sends,
  input packet_t send_packet,
  input logic buffer_empty,
  input packet_t buffer_packet,
  input logic puts,
  input packet_t put_packet,
  input logic [SLOTS-1:0] filled,
  input packet_t memory [SLOTS],
  input logic next_valid,
  input packet_t next_packet,
  input logic out_busy,
  input packet_t out_packet
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Adapter creates no request for L1 or L2, and accepts neither
  localparam logic [KINDS-1:0] MADE = 13'b1_1001_1110_0111;
  localparam int CREDITS_AT_ONCE = 4, CAP_DP = 21, CAP_UP = 22;
  localparam logic [63:0] MAY_CHANGE = 64'b1 << CAP_RAW_FORMAT |
    64'b1 << CAP_STREAMING | 64'b1 << CAP_DP | 64'b1 << CAP_UP;
  function automatic logic is_ours(packet_t p);
    return srcid(p) == ID_ADAPTER && dstid(p) == ID_REMOTE_ADAPTER &&
      p[13:5] == '0 && p[28:22] == '0 && p[61:59] == '0;
  endfunction
  function automatic logic caps_right(logic [63:0] caps);
    return (caps & ~MAY_CHANGE) == 64'b1 << CAP_STACK0 &&
      (!caps[CAP_RAW_FORMAT] || caps[CAP_STREAMING]);
  endfunction
  function automatic logic formed(packet_t p);
    return is_ours(p) && (any_kind(p) & MADE) != '0 &&
      msginfo(p) == INFO_REGULAR &&
      (opcode(p) != OP_MESSAGE_64 || caps_right(data(p)));
  endfunction
  function automatic logic formed_credit(packet_t p);
    return is_ours(p) && is_msg(p, CODE_NOP, '0) &&
      msginfo(p) inside {[1:CREDITS_AT_ONCE]};
  endfunction

  assert_adapter_inside_inv_form_made: assert property (
    sends |-> formed(send_packet));

  assert_adapter_inside_inv_form_buffer: assert property (
      !buffer_empty && is_message(opcode(buffer_packet)) |->
        formed(buffer_packet)
  );

  assert_adapter_inside_inv_form_put: assert property (
    puts |-> formed(put_packet));
  for (genvar i = 0; i < SLOTS; i++) begin : g_slot
    assert_adapter_inside_inv_form_slot: assert property (
      filled[i] |-> formed(memory[i]));
  end

  assert_adapter_inside_inv_form_next: assert property (
      next_valid && is_message(opcode(next_packet)) |->
        formed(next_packet) || formed_credit(next_packet)
  );

  assert_adapter_inside_inv_form_out: assert property (
      out_busy && is_message(opcode(out_packet)) |->
        formed(out_packet) || formed_credit(out_packet)
  );

  assert_adapter_inside_inv_form_parity: assert property (
      out_busy |-> parity_good(out_packet)
  );

  cover_adapter_inside_inv_form_credit: cover property (
      out_busy && formed_credit(out_packet)
  );

endmodule

// FDI in Active requires a complete round of the Active handshake, and while it
// stays there no part of that round is cleared
module word_round_inv
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic fdi_active,
  input logic rdi_active,
  input logic rdi_up,

  // FDI is still up from a Link that has ended
  input logic left_behind,

  // Both messages of both sides were exchanged, and the local side may be in
  // Active for the remote
  input logic round_crossed,
  input logic may_be_active,
  input logic word_out,

  // Record of the round, and the model of when the local side may be in
  // Active
  input logic req_sent,
  input logic req_got,
  input logic rsp_got,
  input logic asked,
  input logic request_there,
  input logic response_there,
  input logic inband_pres,
  input logic link_down,
  input logic starts_over,
  input logic at_linkreset,
  input logic [3:0] next_state,
  input logic [1:0] agreed
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_adapter_inside_inv_round_crossed: assert property (
      fdi_active && rdi_active && !left_behind |-> round_crossed
  );

  assert_adapter_inside_inv_round_may: assert property (
      fdi_active && rdi_up && !left_behind |-> may_be_active
  );

  assert_adapter_inside_inv_round_word: assert property (
      word_out |-> fdi_active && !left_behind
  );

  // The two sides agreed to go down before the round was complete. Its messages
  // no longer count, and FDI goes down without entering Active, with or without
  // a Retrain in between. Without `pl_inband_pres` the block doesn't receive
  // the agreement.
  logic undone;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      undone <= 1'b0;
    end else begin
      undone <= inband_pres && !link_down &&
        (undone || starts_over);
    end
  end

  assert_adapter_inside_inv_round_undone: assert property (
    undone |-> !fdi_active);

  assert_adapter_inside_inv_round_unmoved: assert property (
      undone |-> next_state != STS_ACTIVE
  );

  // Link manager receives the agreement two cycles later, and sets its flag
  // after two more
  assert_adapter_inside_inv_round_received: assert property (
      undone [*5] |-> agreed != '0 || at_linkreset || !rdi_active
  );

  assert_adapter_inside_inv_round_req_there: assert property (
      req_got && rdi_up && !undone |-> request_there
  );

  assert_adapter_inside_inv_round_resp_there: assert property (
      rsp_got && rdi_up && !undone |-> response_there
  );

  assert_adapter_inside_inv_round_requested: assert property (
      req_sent && rdi_up && !undone |-> asked
  );

endmodule

// Every change of FDI to a down state has a cause that the checker has sampled
module ways_down_inv
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_sts,
  input logic rdi_up,
  input logic [3:0] fdi_sts,
  input logic [3:0] fdi_req,

  // View of the checker, each for LinkReset and for Disabled. The local
  // side requests the state, the remote requests it or FDI still has to enter
  // it, and FDI is there or further down.
  input logic [1:0] ours,
  input logic [1:0] theirs,
  input logic [1:0] at,
  input logic left_behind,
  input logic [1:0] ended_in,

  // Flags of the block. The Protocol Layer requests the state, and RDI has
  // been there and FDI still has to follow.
  input logic [3:0] state,
  input logic [3:0] next_state,
  input logic [1:0] asked,
  input logic [1:0] pending,
  input logic [1:0] req_sent,
  input logic [1:0] rsp_received,
  input logic [1:0] req_received,
  input logic [1:0] rsp_left,
  input logic [1:0] agreed
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0][3:0] CODES = {STS_DISABLED, STS_LINKRESET};
  wire [1:0] caused = ours | theirs | at;
  for (genvar i = 0; i < 2; i++) begin : g_way
    always_comb begin
      if (!rst && asked[i]) begin

        assert_adapter_inside_inv_way_requested: assert (ours[i] || at[i]);
    end
    end
    always_comb begin
      if (!rst && pending[i]) begin

        assert_adapter_inside_inv_way_pending: assert (ours[i] || at[i]);
    end
    end

    // The others also hold with RDI down. A request that arrived and isn't
    // answered needs more facts, which are in the marks of prove.tcl.
    always_comb begin
      if (!rst && req_sent[i]) begin

        assert_adapter_inside_inv_way_sent: assert (caused[i]);
    end
    end
    always_comb begin
      if (!rst && rsp_received[i]) begin

        assert_adapter_inside_inv_way_answered: assert (caused[i]);
    end
    end
    always_comb begin
      if (!rst && rsp_left[i]) begin

        assert_adapter_inside_inv_way_answers: assert (caused[i]);
    end
    end
    always_comb begin
      if (!rst && agreed[i]) begin

        assert_adapter_inside_inv_way_agreed: assert (caused[i]);
    end
    end

    assert_adapter_inside_inv_way_goes: assert property (
        next_state == CODES[i] && state != CODES[i] |=> $past(caused[i]) ||
          caused[i] && !at[i] || ours[i]
    );
  end

endmodule

// Proof helpers for the time that the block takes from an error to the
// register, to the Protocol Layer and to its request for LinkError. The rules
// only require that each one arrives.
module error_times_inv
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,

  // Correctable, nonfatal and fatal errors, as input and output on FDI
  input logic [2:0] up_in,
  input logic [2:0] up_out,

  // Parity, three kinds of message, and three signals of the PHY
  input logic [6:0] came,
  input logic [6:0] reported,
  input logic [6:0][5:0] waiting,
  input logic rx_done,
  input logic rx_parity_error,
  input packet_t rx_packet,
  input logic arrived,
  input packet_t arrived_packet,
  input logic fdi_parity_error,

  // Causes that request LinkError, with the slower ones separate. With
  // `pl_trainerror` the PHY enters LinkError without a request.
  input logic fdi_linkerror,
  input logic [3:0] soon_fatal,
  input logic late_fatal,

  // Cause has occurred and isn't answered yet, and the flags of the block for
  // it
  input logic error_owed,
  input logic error_held,
  input logic error_wanted,
  input logic rdi_linkerror,
  input logic rdi_in_linkerror
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int SHOWN = 4, FATAL_SHOWN = 2, SOON = 2, LATE = 12;
  for (genvar i = 0; i < 2; i++) begin : g_up
    assert_adapter_inside_inv_time_shown: assert property (
        up_in[i] |-> ##[0:SHOWN] up_out[i]
    );

    assert_adapter_inside_inv_time_falls: assert property (
        !up_in[i] [*SHOWN] |-> !up_out[i]
    );
  end

  assert_adapter_inside_inv_time_fatal: assert property (
      up_in[2] |-> ##[0:FATAL_SHOWN] up_out[2]
  );

  for (genvar i = 4; i < 7; i++) begin : g_wire
    always_comb begin
      if (!rst) begin

        assert_adapter_inside_inv_time_wire: assert (reported[i] == came[i]);
    end
    end
    always_comb if (!rst) assert_adapter_inside_inv_time_none: assert (
        waiting[i] == '0);
  end

  // Block has a message a cycle later, and reports it after one more
  assert_adapter_inside_inv_time_arrives: assert property (
      rx_done && !rx_parity_error && is_message(opcode(rx_packet)) |=>
        arrived && arrived_packet == $past(rx_packet)
  );
  for (genvar i = 1; i < 4; i++) begin : g_message
    assert_adapter_inside_inv_time_message: assert property (
      came[i] |-> ##2 reported[i]);

    assert_adapter_inside_inv_time_real: assert property (
      reported[i] |-> $past(came[i], 2));

    assert_adapter_inside_inv_time_waits: assert property (
        waiting[i] == 6'($past(came[i])) + 6'($past(came[i], 2))
    );
  end

  // With an undefined opcode the data parity has no meaning
  assert_adapter_inside_inv_time_rx_parity: assert property (
      rx_done && rx_parity_error && (is_known_opcode(opcode(rx_packet)) ||
        !control_parity_good(rx_packet)) |=> reported[0]
  );

  assert_adapter_inside_inv_time_fdi_parity: assert property (
      fdi_parity_error |=> reported[0]
  );

  assert_adapter_inside_inv_time_parity_real: assert property (
      reported[0] |-> $past(came[0])
  );

  assert_adapter_inside_inv_time_parity_waits: assert property (
      waiting[0] == 6'($past(came[0]))
  );

  wire gets_there = rdi_linkerror || rdi_in_linkerror;

  assert_adapter_inside_inv_time_requested: assert property (
      fdi_linkerror |-> ##[0:1] gets_there
  );
  for (genvar i = 0; i < 4; i++) begin : g_soon
    assert_adapter_inside_inv_time_soon: assert property (
        soon_fatal[i] |-> ##[0:SOON] gets_there
    );
  end

  assert_adapter_inside_inv_time_late: assert property (
      late_fatal |-> ##[0:LATE] gets_there
  );

  assert_adapter_inside_inv_time_held: assert property (
      error_held && !rdi_in_linkerror && !$past(rdi_linkerror) |-> error_owed
  );

  assert_adapter_inside_inv_time_wanted: assert property (
      error_wanted && !rdi_in_linkerror |-> error_owed
  );

endmodule

// Causes of the two events that are sent to the registers. Each event comes
// from a few sources inside, a clock or two after the packet.
module error_events_inv (
  input logic clk,
  input logic rst,

  // Events that the rules on the ports have detected
  input logic rx_astray,
  input logic rx_undefined,
  input logic rx_odd,
  input logic rx_parity,
  input logic fdi_odd,
  input logic fdi_parity_error,

  // Nodes refuse a header, the switch drops a message without a valid
  // destination, and the Adapter drops a message that isn't in any table. The
  // switch has two more events that never occur.
  input logic refused,
  input logic fdi_refused,
  input logic dropped,
  input logic undefined,
  input logic [1:0] never,
  input logic parity,
  input logic fdi_parity
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_adapter_inside_inv_event_refused: assert property (
    refused |-> $past(rx_odd));

  assert_adapter_inside_inv_event_fdi_refused: assert property (
      fdi_refused |-> $past(fdi_odd)
  );

  assert_adapter_inside_inv_event_dropped: assert property (
    dropped |-> $past(rx_astray, 2));

  assert_adapter_inside_inv_event_undefined: assert property (
      undefined |-> $past(rx_astray || rx_undefined, 2)
  );

  assert_adapter_inside_inv_event_never: assert property (never == '0);

  assert_adapter_inside_inv_event_parity: assert property (
    parity |-> $past(rx_parity));

  assert_adapter_inside_inv_event_fdi_parity: assert property (
      fdi_parity |-> $past(fdi_parity_error)
  );

endmodule

// Answers to the requests of the remote, from the request on the port until
// the last word of the answer was sent. There is one for Active, for power, for
// LinkReset and for Disabled. Each answer that is being sent or that the block
// still has to send has a request that the rules on the port count.
module answer_owed_inv
  import sideband_packet_pkg::*;
#(
  localparam int ANSWERS = 4, WIDTH = 4
) (
  input logic clk,
  input logic rst,
  input logic rdi_up,

  // Counts of the rules, for requests of this Link and for earlier ones
  input logic [ANSWERS-1:0] asks,
  input logic [ANSWERS-1:0][WIDTH-1:0] open,
  input logic [ANSWERS-1:0][WIDTH-1:0] late,

  // Message that the block receives, and one from the port
  input logic heard,
  input packet_t heard_packet,
  input logic rx_done,
  input packet_t rx_packet,

  // Answer waits to be sent, and one is being sent
  input logic [ANSWERS-1:0] waits,
  input logic [ANSWERS-1:0] goes_out
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Two clocks from the last word on the port until the block evaluates it
  logic [2:1][ANSWERS-1:0] asked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) asked <= '0;
    else asked <= {asked[1], asks};
  end

  assert_adapter_inside_inv_answer_received: assert property (
      heard |->
          $past(rx_done, 2) && heard_packet[63:0] == $past(rx_packet[63:0],
        2)
  );
  for (genvar i = 0; i < ANSWERS; i++) begin : g_answer
    wire [WIDTH:0] counted = open[i] + late[i];
    always_comb begin
      if (!rst && goes_out[i]) begin

        assert_adapter_inside_inv_answer_out: assert (counted != '0);
    end
    end
    always_comb begin
      if (!rst && rdi_up && waits[i]) begin

        assert_adapter_inside_inv_answer_waits: assert (counted != '0);
    end
    end
  end

endmodule

// At most one of the local requests for Active, LinkReset and Disabled is in
// flight or waits for its answer, and a request that is open on the ports is
// open inside
module one_request_inv
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic rdi_up,

  // `pl_inband_pres` was high in the last clock. While it is low, the messages
  // that the link manager creates are dropped and never sent.
  input logic was_up,

  // Flags of the block, for the three in the same order
  input logic [2:0] waiting,
  input logic [2:0] open,

  // Packet that is being sent, and the two cycles until the link manager is
  // notified
  input logic starts,
  input logic [2:0] out,
  input logic [2:1][2:0] left,

  // Request as the ports show it
  input logic request_open,
  input logic asked_nobody,
  input logic [7:0] request_sub,
  input logic request_sent,

  // Request was open when the packet that is being sent started
  input logic open_at_start,

  // State of the requester, which is a request to go down without an
  // answer, one for Active anywhere in flight, and the timer of the request
  // that was sent
  input logic inband_pres,
  input logic down_waits,
  input logic clear_down,
  input logic active_out,
  input logic stall_seen,
  input logic request_leaves,
  input logic time_runs,

  // Flag of an Active request in the queue clears when the request leaves
  // or is canceled
  input logic mark_ends
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire [2:0] shown = {3{request_open && !asked_nobody}} &
    {request_sub == SUB_DISABLE, request_sub == SUB_LINKRESET,
     request_sub == SUB_ACTIVE};
  logic rdi_up_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rdi_up_q <= 1'b0;
    else rdi_up_q <= rdi_up;
  end

  assert_adapter_inside_inv_open_in_up: assert property (
    open != '0 |-> rdi_up || rdi_up_q);

  assert_adapter_inside_inv_one_request: assert property (
      was_up |-> $onehot0({waiting, open})
  );

  // This also holds with FDI in its down state. The request of the remote may
  // have caused that, and the local one still waits for its own answer.
  assert_adapter_inside_inv_open_inside: assert property (rdi_up && was_up |->
    (shown & ~(open | left[1] | left[2])) == '0);

  assert_adapter_inside_inv_none_at_start: assert property (
      rdi_up && starts && out != '0 |-> shown == '0
  );

  // No request opens before its last word was sent, so a condition at its start
  // holds until then
  assert_adapter_inside_inv_sent_is_out: assert property (
      request_sent |-> $onehot(out)
  );

  assert_adapter_inside_inv_known_open: assert property (
      request_open |-> request_sub inside {SUB_ACTIVE, SUB_LINKRESET,
                                           SUB_DISABLE}
  );

  assert_adapter_inside_inv_none_while_out: assert property (
      rdi_up && out != '0 |-> shown == '0
  );

  assert_adapter_inside_inv_began_with_none: assert property (
      out != '0 && !starts |-> !open_at_start
  );

  // While the Link is present the timer of a request to go down always runs. It
  // would stop behind an Active request that was sent as well.
  wire down_alive = down_waits && !clear_down && inband_pres;

  assert_adapter_inside_inv_alive_marks: assert property (
      waiting[0] && inband_pres ##1 !waiting[0] |-> $past(mark_ends)
  );

  assert_adapter_inside_inv_alive_not_both: assert property (
    down_alive |-> !active_out);

  assert_adapter_inside_inv_alive_time_runs: assert property (
      down_alive && !stall_seen && !request_leaves |-> time_runs
  );

  cover_adapter_inside_inv_alive_down_waits: cover property (down_alive);

  cover_adapter_inside_inv_alive_after_active: cover property (
      open[0] ##1 !open[0] ##[1:20] down_alive
  );

endmodule

// Agreement to go down on the pins is registered inside, and no timeout that
// counts only for Active is reported from then on
module down_known_inv (
  input logic clk,
  input logic rst,
  input logic rdi_up,

  // FDI goes down or will do so, and with that or with the answer of the remote
  // the timers for Active end
  input logic goes_down,
  input logic times_end,
  input logic timeout_for_active,

  // The local answers to LinkReset and Disabled, from the queue to the pins,
  // while they are sent, and at their last word
  input logic [1:0] answer_waits,
  input logic [1:0] answer_out,
  input logic our_answer_out,
  input logic their_answer_in,
  input logic fdi_down
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_adapter_inside_inv_time_when_up: assert property (
    timeout_for_active |-> rdi_up);

  assert_adapter_inside_inv_no_time_at_end: assert property (
      times_end |-> !timeout_for_active
  );

  assert_adapter_inside_inv_down_ends_times: assert property (
    goes_down |-> times_end);

  assert_adapter_inside_inv_state_known: assert property (
    rdi_up && fdi_down |-> goes_down);

  assert_adapter_inside_inv_waiting_known: assert property (
      rdi_up && answer_waits != '0 |-> goes_down
  );

  // Flag in the queue may have cleared by then, if `pl_inband_pres` falls
  assert_adapter_inside_inv_out_known: assert property (
      rdi_up && answer_out != '0 |-> goes_down
  );

  assert_adapter_inside_inv_answer_known: assert property (
      rdi_up && our_answer_out |-> goes_down
  );

  assert_adapter_inside_inv_remote_known: assert property (
      rdi_up && their_answer_in |-> times_end
  );

  assert_adapter_inside_inv_remote_follows: assert property (
      rdi_up && their_answer_in ##1 rdi_up |-> goes_down
  );

  assert_adapter_inside_inv_known_stays: assert property (
      rdi_up && goes_down ##1 rdi_up |-> goes_down
  );

endmodule

// Hold of the receive path begins a few clocks after the local answer, and
// the count of the Adapter is never ahead of that of the checker
module response_hold_inv #(
  parameter int TIME_WIDTH = 24
) (
  input logic clk,
  input logic rst,

  // The local answers to LinkReset and Disabled, one and two clocks after their
  // last word, and as the responder is notified that they left
  input logic [1:0] left_1,
  input logic [1:0] left_2,
  input logic [1:0] leaves,
  input logic [1:0] left_mark,

  // Link manager registers an answer
  input logic answered,
  input logic in_down_state,
  input logic in_active_column,
  input logic holds,
  input logic [TIME_WIDTH-1:0] held_for,

  // State of the checker
  input logic we_agreed,
  input logic [TIME_WIDTH:0] last_for,
  input logic [TIME_WIDTH:0] agreed_for
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  function automatic logic is_fresh(int clocks);
    return we_agreed && last_for <= (TIME_WIDTH + 1)'(clocks);
  endfunction

  assert_adapter_inside_inv_hold_left_1: assert property (
    left_1 != '0 |-> is_fresh(0));

  assert_adapter_inside_inv_hold_left_2: assert property (
    left_2 != '0 |-> is_fresh(1));

  assert_adapter_inside_inv_hold_leaves: assert property (
    leaves != '0 |-> left_2 != '0);
  for (genvar i = 0; i < 2; i++) begin : g_kind
    assert_adapter_inside_inv_hold_mark: assert property (
      $rose(left_mark[i]) |-> is_fresh(2));
  end

  assert_adapter_inside_inv_hold_column: assert property (
      $past(in_down_state) |-> !in_active_column
  );

  assert_adapter_inside_inv_hold_answered: assert property (
      answered && in_active_column |-> is_fresh(2)
  );

  assert_adapter_inside_inv_hold_counts: assert property (
      holds |-> we_agreed && {1'b0, held_for} <= agreed_for
  );

endmodule

// Flags of the link manager for a stay in LinkError. One that is set in
// another state would move FDI there with RDI up. They hold in every tick, so a
// step can start anywhere.
module error_marks_inv
  import spec_fdi_pkg::*;
(
  input logic rst,
  input logic rst_q,
  input logic [3:0] state,
  input logic [3:0] fdi_sts_q,
  input logic [3:0] rdi_sts_q,

  // In the checker, FDI has been in LinkError since before the last Reset of
  // RDI
  input logic is_old_q,
  input logic active_waits,
  input logic reset_seen,
  input logic counts,
  input logic disabled_pending,
  input logic linkreset_pending
);

  always_comb begin
    if (!rst && active_waits) begin

      assert_adapter_inside_inv_error_active_waits: assert (state ==
          STS_LINKERROR);
  end
  end

  // This flag lasts a cycle longer than the stay
  always_comb begin
    if (!rst && reset_seen) begin
      assert_adapter_inside_inv_error_reset_seen: assert (
        STS_LINKERROR inside {state, fdi_sts_q});

      assert_adapter_inside_inv_error_reset_left: assert (
        state inside {STS_LINKERROR, STS_RESET});
    end
  end
  always_comb begin
    if (!rst && counts) begin

      assert_adapter_inside_inv_error_counts: assert (
          STS_LINKERROR inside {state, fdi_sts_q});
  end
  end

  // Any other code would lead to LinkError
  always_comb begin
    if (!rst) begin

      assert_adapter_inside_inv_error_state_known: assert (
        state inside {STS_RESET, STS_ACTIVE, STS_PMNAK, STS_LINKRESET,
                      STS_LINKERROR, STS_RETRAIN, STS_DISABLED});
  end
  end

  // RDI was in LinkError first, and the stay of FDI counts as new until RDI
  // leaves
  always_comb begin
    if (!rst && is_old_q) begin

      assert_adapter_inside_inv_error_stale_inside: assert (fdi_sts_q ==
          STS_LINKERROR);
  end
  end
  always_comb begin
    if (!rst && state == STS_LINKERROR) begin

      assert_adapter_inside_inv_error_from_rdi: assert (is_old_q ||
          rdi_sts_q == STS_LINKERROR);
  end
  end

  // No down state of RDI is due once RDI is in LinkError, nor with RDI up
  always_comb begin
    if (!rst && (disabled_pending || linkreset_pending)) begin

      assert_adapter_inside_inv_error_ends_pending: assert (
        rdi_sts_q inside {STS_RESET, STS_LINKRESET, STS_DISABLED});
  end
  end

  // No state remains from before a reset
  always_comb begin
    if (!rst && rst_q) begin

      assert_adapter_inside_inv_error_none_at_start: assert (state ==
          STS_RESET &&
        !disabled_pending && !linkreset_pending);
  end
  end

endmodule

// Relates the timer of the block for the local requests to the count of the
// checker. Both start with the last word of a request, but the block is
// notified of events on the pins two cycles later, and only while RDI is
// Active. The events in between are stored here, so that each cycle follows
// from the one before.
module request_timer_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  parameter int AGE_WIDTH = 25,
  parameter int TAKEN = 8
) (
  input logic clk,
  input logic rst,
  input logic rdi_active,
  input logic rdi_up,
  input logic inband_pres,

  // Packets on the pins one and two cycles ago
  input logic [2:1] tx_done_q,
  input packet_t [2:1] tx_packet_q,
  input logic [2:1] rx_good_q,
  input packet_t [2:1] rx_packet_q,

  // FDI or RDI is going down, and an Active response is no longer expected
  input logic goes_down,

  // Timer of the block and its flags for Active, LinkReset and Disabled
  input logic runs,
  input logic [23:0] timer,
  input logic [2:0] waits,
  input logic [2:0] left,

  // Flags of the block for a request that was sent, also for one from
  // before a Retrain
  input logic [2:0] is_out,
  input logic stall_seen,

  // Request as the checker tracks it
  input logic open_q,
  input logic asked_nobody,
  input logic [7:0] open_sub,
  input logic [AGE_WIDTH-1:0] open_age,
  input logic [TAKEN-1:0] stall_ago,
  input logic [TAKEN-1:0] closed_ago,
  input logic [7:0] closed_sub,
  input logic [AGE_WIDTH-1:0] closed_age
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int KINDS = 3;
  localparam logic [KINDS-1:0][7:0] KIND_SUB = {SUB_DISABLE, SUB_LINKRESET,
                                                SUB_ACTIVE};
  logic [2:1][KINDS-1:0] sent, got, stalled;
  logic [KINDS-1:0] open_kind, closed_kind;
  always_comb begin
    for (int k = 0; k < KINDS; k++) begin
      open_kind[k] = open_q && open_sub == KIND_SUB[k];
      closed_kind[k] = closed_sub == KIND_SUB[k];
      for (int i = 1; i <= 2; i++) begin
        sent[i][k] = tx_done_q[i] &&
          is_msg(tx_packet_q[i], CODE_ADAPTER0_REQ, KIND_SUB[k]);
        got[i][k] = rx_good_q[i] && msginfo(rx_packet_q[i]) != INFO_STALL &&
          is_msg(rx_packet_q[i], CODE_ADAPTER0_RSP, KIND_SUB[k]);
        stalled[i][k] = rx_good_q[i] && msginfo(rx_packet_q[i]) == INFO_STALL &&
          is_msg(rx_packet_q[i], CODE_ADAPTER0_RSP, KIND_SUB[k]);
      end
    end
  end
  logic [2:1] up_q, active_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {up_q, active_q} <= '0;
    end else begin
      up_q <= {up_q[1], rdi_up};
      active_q <= {active_q[1], rdi_active};
    end
  end
  logic went_down;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) went_down <= 1'b0;
    else went_down <= rdi_up && (went_down || goes_down);
  end
  wire known = open_sub inside {SUB_ACTIVE, SUB_LINKRESET, SUB_DISABLE};

  // Events between the pins and the block
  assert_adapter_inside_inv_tie_sent_1: assert property (
      sent[1] != '0 |-> (sent[1] & open_kind) != '0 && open_age == '0
  );

  assert_adapter_inside_inv_tie_sent_2: assert property (
      sent[2] != '0 |-> (sent[2] & open_kind) != '0 && open_age == 1 ||
        closed_ago[0] && (sent[2] & closed_kind) != '0
  );

  assert_adapter_inside_inv_tie_age_0: assert property (
      open_q && open_age == '0 |-> (sent[1] & open_kind) != '0
  );

  assert_adapter_inside_inv_tie_age_1: assert property (
      open_q && open_age == 1 |-> (sent[2] & open_kind) != '0
  );

  assert_adapter_inside_inv_tie_known: assert property (open_q |-> known);

  assert_adapter_inside_inv_tie_closed_known: assert property (
      closed_ago != '0 |-> closed_kind != '0
  );

  assert_adapter_inside_inv_tie_closed_1: assert property (
      closed_ago[0] |-> !up_q[1] || (got[1] & closed_kind) != '0 ||
        sent[1] != '0
  );

  assert_adapter_inside_inv_tie_closed_2: assert property (
      closed_ago[1:0] == 2'b10 |-> !up_q[2] || (got[2] & closed_kind) != '0 ||
        open_q && open_age == 1
  );

  assert_adapter_inside_inv_tie_stall_1: assert property (
      stall_ago[0] && open_q |-> (stalled[1] & open_kind) != '0
  );

  assert_adapter_inside_inv_tie_stall_2: assert property (
      stall_ago[1] && open_q |-> (stalled[2] & open_kind) != '0
  );

  assert_adapter_inside_inv_tie_up_q: assert property (active_q[1] |-> up_q[1]);

  // Request that the block waits for is the one on the pins
  for (genvar k = 0; k < KINDS; k++) begin : g_kind
    assert_adapter_inside_inv_tie_out: assert property (
        is_out[k] && rdi_active && active_q[1] && active_q[2] |->
          open_kind[k] || closed_ago[1:0] != '0 && closed_kind[k]
    );

    assert_adapter_inside_inv_tie_out_up: assert property (
        is_out[k] && rdi_up && up_q[1] && up_q[2] |->
          open_kind[k] || closed_ago[1:0] != '0 && closed_kind[k]
    );

    assert_adapter_inside_inv_tie_out_runs: assert property (
        is_out[k] && runs && timer != '0 |->
          open_kind[k] || closed_ago[1:0] != '0 && closed_kind[k]
    );

    // Block has registered the request on the pins once the delay has
    // passed
    assert_adapter_inside_inv_tie_open: assert property (
        open_kind[k] && !asked_nobody && rdi_active && active_q[1] &&
            active_q[2]
          && open_age > 1 |-> is_out[k]
    );

    assert_adapter_inside_inv_tie_open_runs: assert property (
        open_kind[k] && !asked_nobody && runs && open_age > 1 |-> is_out[k]
    );

    // While it is in flight it is still needed
    assert_adapter_inside_inv_tie_on_way: assert property (
        (sent[1][k] || sent[2][k]) && runs |-> waits[k] && !left[k]
    );
  end

  assert_adapter_inside_inv_tie_nobody: assert property (
    open_q && asked_nobody |->
    is_out == '0);

  assert_adapter_inside_inv_tie_down: assert property (
    !rdi_up && !up_q[1] && !up_q[2] |->
    is_out == '0);

  // Timer is behind the count. Both continue or both restart.
  wire counts = is_out != '0 && runs;

  assert_adapter_inside_inv_tie_behind_open: assert property (
      counts && open_q && timer != '0 |-> AGE_WIDTH'(timer) <= open_age
  );

  assert_adapter_inside_inv_tie_behind_closed: assert property (
      counts && !open_q && timer != '0 |-> closed_ago[1:0] != '0 &&
        AGE_WIDTH'(timer) <= closed_age
  );
  for (genvar i = 2; i < TAKEN; i++) begin : g_stall
    assert_adapter_inside_inv_tie_stall: assert property (
        counts && open_q && stall_ago[i] |-> timer <= 24'(i)
    );
  end

  assert_adapter_inside_inv_tie_starts: assert property (!runs |=> timer <= 1);

  assert_adapter_inside_inv_tie_starts_0: assert property (
    !runs |=> timer == '0);

  assert_adapter_inside_inv_tie_new: assert property (
    sent[2] != '0 |=> timer <= 1);

  // Block is notified of the last word two clocks later, and of a Stall as
  // well. The count is therefore ahead of the timer by that much, and by one
  // more if the Stall was already there in the first clock.
  wire [KINDS-1:0] shown = {KINDS{!asked_nobody}} & open_kind;
  wire off = open_kind[0] && (went_down || goes_down);
  wire up_there = rdi_up && inband_pres;
  wire is_tied = (is_out & shown) != '0 && up_there && timer != '1 && !off;

  assert_adapter_inside_inv_tie_marked: assert property (
    up_there && open_age > 1 && !off |->
    (shown & ~is_out) == '0);

  assert_adapter_inside_inv_tie_first: assert property (
      is_tied && open_age == 2 |-> timer == '0
  );

  assert_adapter_inside_inv_tie_runs_on: assert property (
      is_tied && open_age > 1 && !stall_seen |-> runs
  );

  assert_adapter_inside_inv_tie_stall_receives: assert property (
      is_tied && stall_ago[1] && open_age > 1 |-> stall_seen
  );

  assert_adapter_inside_inv_tie_stall_only: assert property (
      is_tied && stall_seen |-> stall_ago[1]
  );

  // Last Stall set the timer to zero, and it has run for no longer since
  // then
  for (genvar i = 2; i < TAKEN; i++) begin : g_last_stall
    assert_adapter_inside_inv_tie_last_stall: assert property (
        is_tied && stall_ago[i] && open_age > 1 |-> timer <= 24'(i - 2)
    );
  end

  // It has also run for no shorter, counted from the last Stall
  for (genvar i = 2; i < TAKEN; i++) begin : g_stall_low
    assert_adapter_inside_inv_tie_stall_low: assert property (
        is_tied && stall_ago[i] && stall_ago[i-1:0] == '0 && open_age > 1 |->
          timer >= 24'(i - 2)
    );
  end

  assert_adapter_inside_inv_tie_ahead: assert property (
      is_tied && stall_ago == '0 && open_age > 1 |->
        open_age >= AGE_WIDTH'(timer) + 2
  );
  for (genvar n = 2; n < 7; n++) begin : g_near
    assert_adapter_inside_inv_tie_near: assert property (
        is_tied && stall_ago == '0 && open_age > 1 |->
          open_age <= AGE_WIDTH'(timer) + AGE_WIDTH'(n)
    );

    assert_adapter_inside_inv_tie_near_last: assert property (
        is_tied && stall_ago != '0 && stall_ago[1:0] == '0 && open_age > 1 |->
          timer < 24'(TAKEN)
    );
  end

  // Timer is below the count at any time, with or without a Stall
  assert_adapter_inside_inv_tie_below: assert property (
      is_tied && open_age > 1 && stall_ago[1:0] == '0 |->
        AGE_WIDTH'(timer) <= open_age
  );

  // No remote receives a request between two Links
  assert_adapter_inside_inv_tie_nobody_up: assert property (
      rdi_up && open_q |-> !asked_nobody
  );
  for (genvar i = 1; i <= 2; i++) begin : g_got
    assert_adapter_inside_inv_tie_got_open: assert property (
        (got[i] & open_kind) != '0 && up_q[i] |-> open_age < AGE_WIDTH'(i)
    );

    assert_adapter_inside_inv_tie_active_up: assert property (
      active_q[i] |-> up_q[i]);
  end

endmodule

// Tracks an answer to the remote that is being sent. The remote has only one
// request open at a time, and only that one is answered, so the request, the
// flags of the block for it and the answer in the queues are tracked together.
module remote_answer_inv
  import sideband_packet_pkg::*, link_message_pkg::*;
#(
  // Active, LinkReset, Disabled and the refusal of a power state
  localparam int ANSWERS = 4
) (
  input logic clk,
  input logic rst,
  input logic rdi_up,
  input logic inband_pres,

  // Packets on the pins one and two cycles ago
  input logic [2:1] rx_good_q,
  input packet_t [2:1] rx_packet_q,
  input logic [2:1] tx_done_q,
  input packet_t [2:1] tx_packet_q,

  // Each kind of message in the buffer, the queue and on lp_cfg
  input logic [KINDS-1:0] in_buffer,
  input logic [KINDS-1:0] queued,
  input logic [KINDS-1:0] in_out,

  // Flags of the block for the first three
  input logic [2:0] received,
  input logic [2:0] sent,
  input logic [2:0] left,
  input logic refusal_owed,

  // Request as the checker tracks it, and the open and late requests of
  // each kind
  input logic request_open,
  input logic [7:0] request_answer,
  input logic [ANSWERS-1:0] is_open,
  input logic [ANSWERS-1:0] is_late
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [ANSWERS-1:0][7:0] ANSWER_SUB = {SUB_PMNAK, SUB_DISABLE,
                                                    SUB_LINKRESET, SUB_ACTIVE};
  localparam logic [ANSWERS-1:0][3:0] ANSWER_KIND = {4'd11, 4'd7, 4'd6, 4'd5};
  logic [ANSWERS-1:0] is_asked, waits, goes, owed;
  logic [2:1][ANSWERS-1:0] heard, given;
  always_comb begin
    owed = {refusal_owed, received & ~sent};
    for (int k = 0; k < ANSWERS; k++) begin
      is_asked[k] = request_open && request_answer == ANSWER_SUB[k];
      waits[k] = in_buffer[ANSWER_KIND[k]] || queued[ANSWER_KIND[k]];
      goes[k] = in_out[ANSWER_KIND[k]];
      for (int i = 1; i <= 2; i++) begin
        heard[i][k] = rx_good_q[i] && (k == 3 ?
          is_msg(rx_packet_q[i], CODE_ADAPTER0_REQ, SUB_L1) ||
          is_msg(rx_packet_q[i], CODE_ADAPTER0_REQ, SUB_L2) :
          is_msg(rx_packet_q[i], CODE_ADAPTER0_REQ, ANSWER_SUB[k]) &&
            msginfo(rx_packet_q[i]) != INFO_STALL);
        given[i][k] = tx_done_q[i] &&
          is_msg(tx_packet_q[i], CODE_ADAPTER0_RSP, ANSWER_SUB[k]);
      end
    end
  end
  logic [2:1] link_q;
  wire link = rdi_up && inband_pres;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) link_q <= '0;
    else link_q <= {link_q[1], link};
  end
  wire settled_link = link && link_q == '1;

  // Request of the remote is in only one place at a time
  assert_adapter_inside_inv_answer_once: assert property (settled_link |->
    $countones({waits, goes, owed, heard}) <= 1);

  assert_adapter_inside_inv_answer_one_waits: assert property ($onehot0(waits));

  assert_adapter_inside_inv_answer_one_goes: assert property (
    $onehot0({waits, goes}));

  assert_adapter_inside_inv_answer_one_link: assert property (settled_link |->
    $onehot0({waits, goes}));
  for (genvar k = 0; k < ANSWERS; k++) begin : g_answer
    assert_adapter_inside_inv_answer_received_1: assert property (
        heard[1][k] && settled_link |-> is_asked[k]
    );

    assert_adapter_inside_inv_answer_received_2: assert property (
        heard[2][k] && settled_link |-> is_asked[k]
    );

    assert_adapter_inside_inv_answer_pending_link: assert property (
        owed[k] && settled_link |-> is_asked[k]
    );

    assert_adapter_inside_inv_answer_waits: assert property (
        waits[k] && link |-> is_asked[k]
    );

    assert_adapter_inside_inv_answer_waits_link: assert property (
        waits[k] && settled_link |-> is_asked[k]
    );

    assert_adapter_inside_inv_answer_goes: assert property (
        goes[k] && link |-> is_asked[k]
    );

    assert_adapter_inside_inv_answer_goes_link: assert property (
        goes[k] && settled_link |-> is_asked[k]
    );

    // Checker counts the request from the same packet on
    assert_adapter_inside_inv_answer_counted_link: assert property (
        is_asked[k] && link |-> is_open[k]
    );

    // Once the Link has ended, a request that is still inside is late
    assert_adapter_inside_inv_answer_late: assert property (
        waits[k] || goes[k] |-> is_open[k] || is_late[k]
    );

    assert_adapter_inside_inv_answer_late_goes: assert property (
        goes[k] |-> is_open[k] || is_late[k]
    );

    // Once the answer has been sent the request has ended
    assert_adapter_inside_inv_answer_over: assert property (
        given[1][k] && link |-> !is_asked[k]
    );
  end

  // The three flags of the block are set in order
  for (genvar k = 0; k < 3; k++) begin : g_note
    assert_adapter_inside_inv_note_where: assert property (
        sent[k] && !left[k] && settled_link |->
          waits[k] || goes[k] || given[1][k] || given[2][k]
    );

    assert_adapter_inside_inv_note_waits: assert property (
        (waits[k] || goes[k]) && settled_link |-> sent[k] && !left[k]
    );

    assert_adapter_inside_inv_note_given: assert property (
        (given[1][k] || given[2][k]) && settled_link |-> sent[k] && !left[k]
    );

    assert_adapter_inside_inv_note_received: assert property (
        heard[2][k] && settled_link |-> !(received[k] && !left[k])
    );

    assert_adapter_inside_inv_note_order: assert property (
      sent[k] |-> received[k]);
  end

  assert_adapter_inside_inv_answer_refusal: assert property (
      refusal_owed |-> !waits[3] && !goes[3]
  );

  cover_adapter_inside_inv_answer_late: cover property (
      |{waits, goes} && !link && link_q == '0
  );

endmodule

// Time that `lp_wake_req` can stay low while a message of the link manager
// waits. It rises for the first message, once an earlier handshake has
// finished, and then stays high until no message is left. A message therefore
// waits for it at most once.
module wake_low_inv (
  input logic clk,
  input logic rst,
  input logic inband_pres,
  input logic no_credit,

  // Message is queued and hasn't started, is in the queue, and is being sent
  input logic owes,
  input logic queued,
  input logic out_busy,
  input logic rdi_up,
  input logic wake_req,
  input logic wake_ack
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [3:0] low_for;
  wire low = owes && inband_pres && !wake_req;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) low_for <= '0;
    else if (!low) low_for <= '0;
    else if (!no_credit && low_for != '1) low_for <= low_for + 1'b1;
  end
  for (genvar n = 1; n < 9; n++) begin : g_low
    assert_adapter_inside_inv_wake_low: assert property (low_for <= 4'(n));

    assert_adapter_inside_inv_wake_low_ack: assert property (
        low_for >= 4'(n) |-> !wake_ack || wake_req
    );
  end

  // While the remote is present the old acknowledge never blocks the request
  assert_adapter_inside_inv_wake_no_stale_ack: assert property (
      inband_pres |-> wake_req || !wake_ack
  );

  // Nothing of the previous Link remains when RDI comes up, or while a new one
  // trains
  logic fresh_q, up_q;
  wire fresh = !rdi_up && (!inband_pres || fresh_q);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {fresh_q, up_q} <= 2'b10;
    else {fresh_q, up_q} <= {fresh, rdi_up};
  end

  assert_adapter_inside_inv_wake_rise_pending: assert property (
    rdi_up && !up_q |-> !owes);

  assert_adapter_inside_inv_wake_rise_queued: assert property (
    rdi_up && !up_q |-> !queued);

  assert_adapter_inside_inv_wake_rise_fresh: assert property (
    rdi_up && !up_q |-> fresh_q);

  assert_adapter_inside_inv_wake_fresh_pending: assert property (
      fresh && fresh_q && inband_pres |-> !owes
  );

  assert_adapter_inside_inv_wake_fresh_queued: assert property (
      fresh && fresh_q && inband_pres |-> !queued
  );

  assert_adapter_inside_inv_wake_low_now: assert property (
    low_for != '0 |-> owes || !queued);

  assert_adapter_inside_inv_wake_stays: assert property (
      owes && inband_pres && wake_req |=> wake_req || !owes || !inband_pres
  );

  assert_adapter_inside_inv_wake_queued: assert property (
      queued && inband_pres && wake_req |=> wake_req || !queued || !inband_pres
  );

  assert_adapter_inside_inv_wake_out: assert property (
    out_busy && inband_pres |-> wake_req);

  assert_adapter_inside_inv_wake_out_up: assert property (
      out_busy && inband_pres && rdi_up |-> wake_req
  );

  assert_adapter_inside_inv_wake_out_ack: assert property (
      out_busy && inband_pres |-> wake_req && wake_ack
  );

  assert_adapter_inside_inv_wake_low_up: assert property (
      owes && inband_pres && rdi_up && !wake_req |-> queued
  );

endmodule


// Relates a message in flight to the window in which the checker still accepts
// it as requested. The window restarts for as long as the reason holds, and
// both sides count the same clocks from then on.
module message_window_inv #(
  parameter int WINDOW = 50,
  localparam int LEFT_WIDTH = $clog2(WINDOW + 1),
  localparam int WIDTH = 8
) (
  input logic clk,
  input logic rst,
  input logic inband_pres,

  // Clock without a credit or during the wake handshake doesn't count. One
  // with `lp_wake_req` still low does.
  input logic no_credit,
  input logic asleep,
  input logic [3:0] low_for,

  // Path through buffer and queue, and `lp_cfg`
  input logic waits,
  input logic goes,
  input logic [1:0] beat,

  // Message is queued and hasn't started, and the time since then from
  // message_wait_inv
  input logic owes,
  input logic [WIDTH-1:0] owed_for,

  // Reason as the checker tracks it, and the rest of the window
  input logic stands,
  input logic late,
  input logic [LEFT_WIDTH-1:0] left
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire here = waits || goes;
  logic here_q;
  logic [WIDTH-1:0] here_for;
  logic [3:0] lapsed_for, slept;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {here_q, here_for, slept} <= '0;
      lapsed_for <= '1;
    end else begin
      here_q <= here;
      if (!here) here_for <= '0;
      else if (!no_credit && here_for != '1) here_for <= here_for + 1'b1;
      if (!owes) slept <= '0;
      else if (!no_credit && asleep && slept != '1) slept <= slept + 1'b1;
      if (stands) lapsed_for <= '0;
      else if (lapsed_for != '1) lapsed_for <= lapsed_for + 1'b1;
    end
  end

  assert_adapter_inside_inv_window_waits: assert property (
    waits |-> stands || left != '0);

  assert_adapter_inside_inv_window_goes: assert property (
    goes |-> stands || left != '0);

  assert_adapter_inside_inv_window_late: assert property (
    here |-> stands || late);
  for (genvar n = 0; n < 6; n++) begin : g_slack
    assert_adapter_inside_inv_window_slack: assert property (here && !stands |->
      WIDTH'(left) + here_for + WIDTH'(n) >= WIDTH'(WINDOW));

    assert_adapter_inside_inv_window_lapse_new: assert property (
        here && !here_q && !stands |-> lapsed_for <= 4'(n)
    );
  end
  for (genvar n = 36; n < WINDOW; n++) begin : g_most
    assert_adapter_inside_inv_window_most: assert property (
      here |-> here_for <= WIDTH'(n));

    assert_adapter_inside_inv_window_beats: assert property (
        goes && !owes |-> here_for <= WIDTH'(n) + WIDTH'(beat)
    );
  end
  for (genvar n = 3; n < 9; n++) begin : g_slept
    assert_adapter_inside_inv_window_slept: assert property (slept <= 4'(n));
  end

  // `asleep` is high only when nothing is ahead of the message, so both times
  // together stay in the window
  for (genvar n = 40; n < WINDOW; n++) begin : g_sum
    assert_adapter_inside_inv_window_sum: assert property (
        owes |-> owed_for + WIDTH'(slept) <= WIDTH'(n)
    );
  end

  // `asleep` is high only before the first clock in which the message counts
  assert_adapter_inside_inv_window_asleep: assert property (
      owes && inband_pres && asleep |-> owed_for == '0
  );
  for (genvar n = 0; n < 3; n++) begin : g_asleep
    assert_adapter_inside_inv_window_asleep_for: assert property (
        owes && inband_pres && asleep |-> slept <= low_for + 4'(n)
    );

    assert_adapter_inside_inv_window_here_low: assert property (
        owes && inband_pres && asleep |->
            here_for <= WIDTH'(low_for) + WIDTH'(n)
    );
  end
  for (genvar n = 0; n < 3; n++) begin : g_same
    assert_adapter_inside_inv_window_same: assert property (
      owes && inband_pres |->
      here_for <= owed_for + WIDTH'(slept) + WIDTH'(n));
  end

  cover_adapter_inside_inv_window_low: cover property (
    here && !stands && left < 6'd25);

endmodule
