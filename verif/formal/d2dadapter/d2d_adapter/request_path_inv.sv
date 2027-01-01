// Proof helpers that track the one open register request with the watched tag,
// from the port through the queues and the registers to its completion. Each
// place that can hold a packet with that tag has a small fact of its own, that
// the request is there and nowhere else. No request is therefore lost or
// answered twice.

module request_path_inv
  import sideband_packet_pkg::*;
#(
  // Request of the Protocol Layer has its own context, and nothing drops it
  parameter bit FROM_LAYER = 1'b1,
  parameter int SLOTS = 32,
  parameter int CONTEXTS = 5,
  localparam int SLOT_WIDTH = $clog2(SLOTS)
) (
  input logic clk,
  input logic rst,

  // Link is present, and with it the requests that count. The other two are
  // its start and its end.
  input logic link_here,
  input logic link_starts,
  input logic link_ends,
  input logic [4:0] tracked_tag,
  input logic [7:0] watched_enables,

  // Port as the checkers sample it, with a complete good request, an open
  // request and the last word of a completion
  input logic asks,
  input packet_t ask_packet,
  input logic tag_open,
  input logic answers,

  // State of the same request in the register checker
  input logic access_open,
  input logic reached,
  input logic other_asked,

  // For the checker of the other port the requests of this port are the other
  // ones
  input logic rival_asked,

  // Behind the port, for this request and for others
  input logic arrives,
  input packet_t arrive_packet,

  // Deserializer drops the packet that it has started to receive
  input logic in_busy,
  input logic in_dropped,
  input logic [4:0] in_opcode,
  input logic queue_puts,
  input logic queue_takes,
  input logic [SLOT_WIDTH-1:0] queue_in,
  input logic [SLOT_WIDTH-1:0] queue_out,
  input logic queue_maybe_full,
  input packet_t queue_memory [SLOTS],

  // Buffer in front of the mailbox, which both ports use
  input logic shared_puts,
  input logic shared_takes,
  input logic shared_in,
  input logic shared_out,
  input logic shared_maybe_full,
  input packet_t shared_memory [2],
  input logic [1:0] shared_from_rdi,

  // This many of the requests that were in it when the Link went down are to be
  // dropped
  input logic [1:0] shared_drops,

  // Mailbox accepts a request, and the context that it uses
  input logic context_takes,
  input logic [2:0] context_in,
  input logic [CONTEXTS-1:0] context_valid,
  input logic [CONTEXTS-1:0] context_pending,
  input logic [CONTEXTS-1:0] context_ready,
  input logic [CONTEXTS-1:0][4:0] context_tag,
  input logic [CONTEXTS-1:0][7:0] context_enables,
  input logic [CONTEXTS-1:0][2:0] context_status,
  input logic [1:0] mapper_state,
  input logic [2:0] mapper_context,
  input logic context_gives,
  input logic [2:0] context_out,

  // Buffer after the mailbox, the queue of the completions and the
  // serializer
  input logic buffer_empty,
  input packet_t buffer_packet,
  input logic out_puts,
  input logic out_takes,
  input logic [SLOT_WIDTH-1:0] out_in,
  input logic [SLOT_WIDTH-1:0] out_out,
  input logic out_maybe_full,
  input packet_t out_memory [SLOTS],
  input logic send_starts,
  input packet_t send_packet,
  input logic sending,
  input logic [1:0] send_beat,
  input logic [1:0] send_last_beat,
  input packet_t send_rest,

  // Word count of the port and the words of a packet that it has sampled
  input logic [1:0] pin_word,
  input packet_t pin_held,

  // Packet model of the port has lost its position, which never happens
  // here
  input logic pin_lost,

  // Clock after a reset, in which the rules of the port are off, and the
  // number of words of a request that have arrived
  input logic just_reset,
  input logic [1:0] ask_word,

  // For the port of the Protocol Layer, the credits in use, a request that is
  // arriving, one that ended a cycle ago, and the credits that the block still
  // has to return
  input logic [SLOT_WIDTH+1:0] credits_out,
  input logic packet_in_progress,
  input logic ended_q,
  input logic [SLOT_WIDTH:0] credits_owed,

  // Request that isn't stored returns its credit at once
  input logic returns_early,

  // Output is stalled, and the packets of the queues before and after this
  // one
  input logic out_held,
  input logic goes_first,
  input logic goes_last,

  // From here on the registers accept and answer requests
  input logic play_along,

  // Rules that wait for an answer, and the event that ends their wait
  input logic [1:0] rule_waits,
  input logic [1:0] rule_ends,

  // Reference values for the content of each place, see request_content_inv
  input serial_t access_header,
  input serial_t access_data,
  input logic access_asking,
  input logic access_answered,
  input logic access_unsupported,
  input logic access_error,
  input serial_t access_rdata,
  input logic [CONTEXTS-1:0] context_write,
  input logic [CONTEXTS-1:0] context_is_64,
  input logic [CONTEXTS-1:0][23:0] context_offset,
  input logic [CONTEXTS-1:0][63:0] context_wdata,
  input logic [CONTEXTS-1:0][63:0] context_header,
  input logic [CONTEXTS-1:0][63:0] context_rdata,

  // Facts about the other port, which the shared places need too
  input logic rival_right,
  output logic all_right,

  // Request that looks like the watched one hasn't reached the registers
  output logic alike_here,

  // Nothing is arriving or with the registers
  input logic rival_empty,
  output logic empty_here
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  function automatic logic is_access(packet_t p);
    return is_register_request(opcode(p));
  endfunction
  function automatic logic is_mine(packet_t p);
    return tag(p) == tracked_tag;
  endfunction
  function automatic logic goes_to_port(packet_t p);
    return is_completion(opcode(p)) && dstid(p)[2] == !FROM_LAYER;
  endfunction
  function automatic logic looks_alike(logic [7:0] enables);
    return enables[3:0] == watched_enables[3:0];
  endfunction

  // Link may start in the clock in which RDI enters LinkError. It has then
  // ended before it began, and its first request is dropped.
  logic stillborn;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) stillborn <= 1'b0;
    else stillborn <= link_starts && link_ends;
  end
  wire here = FROM_LAYER || link_here && !stillborn;

  //////////////////////
  // Request location //
  //////////////////////
  typedef enum logic [2:0] {
    NOWHERE, ARRIVED, IN_QUEUE, IN_SHARED, IN_CONTEXT, IN_BUFFER, IN_OUT_QUEUE,
    GOES_OUT
  } place_t;
  place_t place;
  logic [SLOT_WIDTH-1:0] slot;

  wire leaves_queue = queue_takes && slot == queue_out;
  wire leaves_shared = shared_takes && slot[0] == shared_out;
  wire leaves_context = context_gives && slot[2:0] == context_out;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {place, slot} <= {NOWHERE, SLOT_WIDTH'(0)};
    else if (asks && is_mine(ask_packet)) begin
      {place, slot} <= {ARRIVED, SLOT_WIDTH'(0)};
    end else if (link_starts) begin
      place <= NOWHERE;
    end else begin
      unique case (place)
        ARRIVED: begin
          {place, slot} <= queue_puts ? {IN_QUEUE, queue_in} :
            {NOWHERE, SLOT_WIDTH'(0)};
        end
        IN_QUEUE: begin
          if (leaves_queue) begin
            {place, slot} <= shared_puts ?
              {IN_SHARED, SLOT_WIDTH'(shared_in)} : {NOWHERE, SLOT_WIDTH'(0)};
          end
        end
        IN_SHARED: begin
          if (leaves_shared) begin
            {place, slot} <= context_takes ?
              {IN_CONTEXT, SLOT_WIDTH'(context_in)} :
              {NOWHERE, SLOT_WIDTH'(0)};
          end
        end
        IN_CONTEXT: begin
          if (leaves_context) begin
            {place, slot} <= out_puts ? {IN_OUT_QUEUE, out_in} :
              {IN_BUFFER, SLOT_WIDTH'(0)};
          end
        end
        IN_BUFFER: begin
          if (out_puts) {place, slot} <= {IN_OUT_QUEUE, out_in};
        end
        IN_OUT_QUEUE: begin
          if (out_takes && slot == out_out) begin
            {place, slot} <= {GOES_OUT, SLOT_WIDTH'(0)};
          end
        end
        GOES_OUT: if (answers) place <= NOWHERE;
        default: ;
      endcase
    end
  end
  function automatic logic is_at(place_t p, int s);
    return place == p && slot == SLOT_WIDTH'(s);
  endfunction

  //////////////////////
  // Registered input //
  //////////////////////
  logic asks_q;
  packet_t ask_packet_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {asks_q, ask_packet_q} <= '0;
    else {asks_q, ask_packet_q} <= {asks, ask_packet};
  end
  wire arrives_request = arrives && is_access(arrive_packet);

  assert_request_path_inv_way_arrives: assert property (
      arrives_request |-> asks_q && arrive_packet == ask_packet_q
  );

  assert_request_path_inv_way_arrived: assert property (
      here && !link_ends && asks_q |-> arrives_request
  );

  assert_request_path_inv_way_dropped: assert property (
      in_dropped |-> in_busy && !(here && is_access(packet_t'(in_opcode)))
  );

  if (FROM_LAYER) begin : g_layer
    assert_request_path_inv_way_returns: assert property (returns_early |-> ended_q);
  end

  // Watched tag is only in one place, and that is the expected one. All
  // facts form one induction, so each has a bit in `right`.
  wire [SLOT_WIDTH:0] queue_count = {queue_in == queue_out && queue_maybe_full,
    SLOT_WIDTH'(queue_in - queue_out)};
  wire [SLOT_WIDTH:0] out_count = {out_in == out_out && out_maybe_full,
    SLOT_WIDTH'(out_in - out_out)};
  wire [1:0] shared_count = {shared_in == shared_out && shared_maybe_full,
    shared_in ^ shared_out};
  logic [1:0] shared_used, shared_mine;
  always_comb begin
    if (shared_in == shared_out) shared_used = {2{shared_maybe_full}};
    else shared_used = 2'b01 << shared_out;
    for (int i = 0; i < 2; i++) begin
      shared_mine[i] = shared_used[i] && is_access(shared_memory[i]) &&
        shared_from_rdi[i] == !FROM_LAYER;
    end
  end
  logic [SLOTS-1:0] queue_used, out_used;
  always_comb begin
    for (int i = 0; i < SLOTS; i++) begin
      queue_used[i] = {1'b0, SLOT_WIDTH'(i - queue_out)} < queue_count;
      out_used[i] = {1'b0, SLOT_WIDTH'(i - out_out)} < out_count;
    end
  end
  function automatic logic is_context(int i);
    return FROM_LAYER ? i == CONTEXTS - 1 : i < CONTEXTS - 1;
  endfunction
  function automatic logic with_registers(int i);
    return mapper_state[0] && mapper_context == 3'(i);
  endfunction

  // Packet that is being sent, as it was loaded
  packet_t sent;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) sent <= '0;
    else if (send_starts) sent <= send_packet;
  end
  localparam int HEADER_BITS = 62;
  wire sent_completes = sending && is_completion(opcode(sent));

  // Until another request looks the same to the registers, every packet that
  // looks like the watched request is that request, and the registers haven't
  // received it yet
  wire not_yet = access_open && !reached;
  wire arrives_alike = arrives_request &&
    looks_alike(byte_enables(arrive_packet));

  logic [SLOTS-1:0] queue_alike;
  logic [1:0] shared_alike;
  logic [CONTEXTS-1:0] context_alike;
  always_comb begin
    for (int i = 0; i < SLOTS; i++) begin
      queue_alike[i] = queue_used[i] &&
        looks_alike(byte_enables(queue_memory[i]));
    end
    for (int i = 0; i < 2; i++) begin
      shared_alike[i] = shared_used[i] && is_access(shared_memory[i]) &&
        looks_alike(byte_enables(shared_memory[i]));
    end
    for (int i = 0; i < CONTEXTS; i++) begin
      context_alike[i] = context_pending[i] && looks_alike(context_enables[i]);
    end
  end
  assign alike_here = arrives_alike || |queue_alike || |shared_alike ||
    |context_alike;

  // Tracking can't stay off unnoticed, so it has to be on when nothing is left.
  // The registers may still have a request whose Link has ended.
  assign empty_here = !access_open && !asks_q && queue_count == '0 &&
    shared_count == '0 && context_valid == '0 && mapper_state == '0;

  assert_request_path_inv_way_watch_back: assert property (
      (empty_here && rival_empty)[*2] |-> !other_asked
  );

  typedef struct packed {
    logic [SLOTS-1:0] queue, out_queue, out_final, once_queue, once_rival;
    logic [CONTEXTS-1:0] at_context, final_status, stage, once_context;
    logic [1:0] shared, once_shared;
    logic room, drops, not_dropped, port, one_answer, buffer, buffer_final;
    logic word, length, first, first_out, second, second_out, sent_final;
    logic buffer_dstid, open_alike, slot_real, only_answers;
    logic held_empty, not_lost, fresh;
    logic goes_out, open, once_port, once_port_rival;
  } facts_t;
  facts_t right;
  always_comb begin
    for (int i = 0; i < SLOTS; i++) begin
      right.queue[i] = !here ||
        (queue_used[i] && is_mine(queue_memory[i])) == is_at(IN_QUEUE, i);
      right.out_queue[i] = !here ||
        (out_used[i] && is_mine(out_memory[i])) == is_at(IN_OUT_QUEUE, i);
      right.out_final[i] = !out_used[i] || is_completion(opcode(out_memory[i]))
        && status(out_memory[i]) != STATUS_STALL;
      right.once_queue[i] = other_asked || !queue_alike[i] ||
        is_at(IN_QUEUE, i) && not_yet;
      right.once_rival[i] = rival_asked || !queue_alike[i];
    end
    for (int i = 0; i < CONTEXTS; i++) begin
      right.at_context[i] = !here || (is_context(i) && context_valid[i] &&
        context_tag[i] == tracked_tag) == is_at(IN_CONTEXT, i);
      right.final_status[i] = !context_valid[i] ||
        context_status[i] != STATUS_STALL;

      // Each context waits for the registers, is with them or has its answer
      right.stage[i] = context_valid[i] ? $onehot({context_pending[i],
        context_ready[i], with_registers(i)}) :
        !context_pending[i] && !context_ready[i] && !with_registers(i);
      right.once_context[i] = other_asked || !context_alike[i] ||
        is_at(IN_CONTEXT, i) && not_yet;
    end
    for (int i = 0; i < 2; i++) begin
      right.shared[i] = !here ||
        (shared_mine[i] && is_mine(shared_memory[i])) == is_at(IN_SHARED, i);
      right.once_shared[i] = other_asked || !shared_alike[i] ||
        is_at(IN_SHARED, i) && not_yet;
    end

    // Each request in the queue of the Protocol Layer has a credit, so there is
    // always space for one more
    right.room = !FROM_LAYER || (SLOT_WIDTH + 2)'(queue_count) + credits_owed +
      ended_q + packet_in_progress <= credits_out && credits_out <= SLOTS;
    right.drops = shared_drops <= shared_count;
    right.not_dropped = FROM_LAYER || !here || place != IN_SHARED ||
      shared_drops <= 2'(slot[0] ^ shared_out);
    right.port = !here ||
      (asks_q && is_mine(ask_packet_q)) == (place == ARRIVED);
    right.one_answer = mapper_state != 2'b11;
    right.buffer = !here || (!buffer_empty && goes_to_port(buffer_packet) &&
      is_mine(buffer_packet)) == (place == IN_BUFFER);
    right.buffer_final = buffer_empty || !is_completion(opcode(buffer_packet))
      || status(buffer_packet) != STATUS_STALL;
    right.buffer_dstid = buffer_empty || !is_completion(opcode(buffer_packet))
      || dstid(buffer_packet) inside {3'b000, 3'b101};

    // Words are sent as they were loaded, and the port has sampled the
    // earlier ones
    right.word = pin_word == (sending ? send_beat : '0);
    right.length = !sending || send_beat <= send_last_beat &&
      send_last_beat == (has_data(opcode(sent)) ? 2'd3 : 2'd1);
    right.first = !sending || send_beat != '0 ||
      send_rest[HEADER_BITS-1:0] == sent[HEADER_BITS-1:0];
    right.first_out = !sending || send_beat == '0 ||
      pin_held[31:0] == sent[31:0];
    right.second = !sending || send_beat != 2'd1 ||
      send_rest[HEADER_BITS-33:0] == sent[HEADER_BITS-1:32];
    right.second_out = !sending || !send_beat[1] ||
      pin_held[HEADER_BITS-1:32] == sent[HEADER_BITS-1:32];
    right.held_empty = FROM_LAYER || pin_held >> {pin_word, 5'b0} == '0;

    // Places with fewer slots, and all packets that go to the Protocol
    // Layer
    right.slot_real = place == IN_SHARED ? slot < SLOT_WIDTH'(2) :
      place != IN_CONTEXT || slot < SLOT_WIDTH'(CONTEXTS);
    right.only_answers = !FROM_LAYER || !sending ||
      is_completion(opcode(sent));
    right.not_lost = !pin_lost;
    right.fresh = !just_reset || place == NOWHERE && !tag_open &&
      ask_word == '0 && credits_out == '0;
    right.sent_final = !sent_completes || status(sent) != STATUS_STALL;
    right.goes_out = !here ||
      (sent_completes && is_mine(sent)) == (place == GOES_OUT);

    // Tag is open exactly as long as the request is in one of the places
    right.open = !here || tag_open == (place != NOWHERE);
    right.open_alike = !here || !access_open || tag_open;
    right.once_port = other_asked || !arrives_alike ||
      place == ARRIVED && not_yet;
    right.once_port_rival = rival_asked || !arrives_alike;
  end
  assign all_right = &right;

  assert_request_path_inv_way_all: assert property (all_right && rival_right);
  for (genvar i = 0; i < $bits(facts_t); i++) begin : g_right
    // From any state in which all facts hold, each one also holds a clock later
    assert_request_path_inv_way_stays: assert property (
        all_right && rival_right |=> right[i]
    );

    assert_request_path_inv_way_right: assert property (right[i]);
  end

  //////////////
  // Progress //
  //////////////
  // The head of each queue leaves, each context gives its answer, and the later
  // entries move closer to the head. A new Link starts with nothing in flight.
  wire runs = play_along && here;
  wire [SLOT_WIDTH-1:0] queue_ahead = slot - queue_out;
  wire [SLOT_WIDTH-1:0] out_ahead = slot - out_out;

  assert_request_path_inv_wait_queue_head: assert property (
      runs && queue_count != '0 |-> s_eventually (queue_takes || !here)
  );

  assert_request_path_inv_wait_shared_head: assert property (
      runs && shared_count != '0 |-> s_eventually (shared_takes || !here)
  );

  // Place that holds the request is occupied. Its content doesn't matter
  // from here on.
  always_comb begin
    if (!rst && here) begin
      if (place == IN_QUEUE) assert_request_path_inv_wait_in_queue: assert (queue_used[slot]);
      if (place == IN_SHARED) begin
        assert_request_path_inv_wait_in_shared: assert (shared_used[slot[0]] &&
          slot < SLOT_WIDTH'(2));
    end
      if (place == IN_CONTEXT) begin
        assert_request_path_inv_wait_in_context: assert (context_valid[slot[2:0]] &&
          slot < SLOT_WIDTH'(CONTEXTS) && is_context(int'(slot)));
    end
      if (place == IN_BUFFER) begin
        assert_request_path_inv_wait_in_buffer: assert (!buffer_empty &&
          goes_to_port(buffer_packet) &&
          dstid(buffer_packet) inside {3'b000, 3'b101});
    end
      if (place == IN_OUT_QUEUE) begin
        assert_request_path_inv_wait_in_out_queue: assert (out_used[slot]);
    end
    end
  end

  // One packet leaves the last queue every four clocks, once the port is awake
  wire out_waits = out_count != '0;
  localparam int LONGEST = 4;

  assert_request_path_inv_wait_wakes: assert property (
      out_waits |-> s_eventually !(out_held && out_waits)
  );

  assert_request_path_inv_wait_awake: assert property (
      out_waits && !out_held |=> !(out_waits && out_held)
  );
  logic [2:0] head_age;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) head_age <= '0;
    else if (!out_waits || out_held || out_takes || goes_first) head_age <= '0;
    else if (head_age != '1) head_age <= head_age + 1'b1;
  end

  assert_request_path_inv_wait_alone: assert property (
      FROM_LAYER |-> !goes_first && !goes_last
  );

  // End of a Link empties the queue, and the count follows a clock later
  assert_request_path_inv_wait_beats: assert property (
      (FROM_LAYER || out_waits) |-> head_age < 3'(LONGEST) &&
        head_age + 3'(sending ? send_beat : 2'd3) <= 3'd6
  );

  assert_request_path_inv_wait_out_head: assert property (
      runs && out_waits |-> s_eventually (out_takes || !here)
  );
  for (genvar i = 0; i < CONTEXTS; i++) begin : g_context
    if (FROM_LAYER ? i == CONTEXTS - 1 : i < CONTEXTS - 1) begin : g_own
      assert_request_path_inv_wait_requests: assert property (
          runs && context_pending[i] |->
            s_eventually (!context_pending[i] || !here)
      );

      assert_request_path_inv_wait_registers: assert property (
          runs && with_registers(i) |->
            s_eventually (!with_registers(i) || !here)
      );

      assert_request_path_inv_wait_gives: assert property (
          runs && context_ready[i] |->
            s_eventually (!context_ready[i] || !here)
      );

      // The context requests the registers, waits for them and then has its
      // answer
      wire [1:0] to_go = context_pending[i] ? 2'd3 :
        with_registers(i) ? 2'd2 : 2'd1;

      assert_request_path_inv_wait_context_step: assert property (
          ##1 $past(is_at(IN_CONTEXT, i)) && is_at(IN_CONTEXT, i) && here |->
            to_go <= $past(to_go)
      );

      assert_request_path_inv_wait_context_stage: assert property (
          is_at(IN_CONTEXT, i) && here |-> $onehot({context_pending[i],
            with_registers(i), context_ready[i]})
      );
      for (genvar n = 1; n <= 3; n++) begin : g_to_go
        assert_request_path_inv_wait_context_less: assert property (
            runs && is_at(IN_CONTEXT, i) && to_go == 2'(n) |-> s_eventually
              (!is_at(IN_CONTEXT, i) || to_go < 2'(n) || !here)
        );
      end

      assert_request_path_inv_wait_context: assert property (
          runs && is_at(IN_CONTEXT, i) |->
            s_eventually (!is_at(IN_CONTEXT, i) || !here)
      );
    end
  end

  // In a queue the request only moves toward the head, by one for each packet
  // that leaves
  function automatic logic [SLOT_WIDTH-1:0] moved(
    logic [SLOT_WIDTH-1:0] ahead, logic takes);
    return ahead - SLOT_WIDTH'(takes);
  endfunction
  wire shared_ahead = slot[0] ^ shared_out;

  assert_request_path_inv_wait_queue_step: assert property (
      ##1 $past(place) == IN_QUEUE && here && place == IN_QUEUE |->
        queue_ahead == moved($past(queue_ahead), $past(queue_takes)) &&
        !($past(queue_takes) && $past(queue_ahead) == '0)
  );

  assert_request_path_inv_wait_shared_step: assert property (
      ##1 $past(place) == IN_SHARED && here && place == IN_SHARED |->
        shared_ahead == ($past(shared_ahead) && !$past(shared_takes)) &&
        !($past(shared_takes) && !$past(shared_ahead))
  );

  assert_request_path_inv_wait_out_step: assert property (
      ##1 $past(place) == IN_OUT_QUEUE && here && place == IN_OUT_QUEUE |->
        out_ahead == moved($past(out_ahead), $past(out_takes)) &&
        !($past(out_takes) && $past(out_ahead) == '0)
  );
  for (genvar i = 0; i < SLOTS; i++) begin : g_ahead
    assert_request_path_inv_wait_queue: assert property (
        runs && place == IN_QUEUE && queue_ahead == SLOT_WIDTH'(i) |->
          s_eventually (place != IN_QUEUE || queue_ahead < SLOT_WIDTH'(i) ||
            !here)
    );

    assert_request_path_inv_wait_out: assert property (
        runs && place == IN_OUT_QUEUE && out_ahead == SLOT_WIDTH'(i) |->
          s_eventually (place != IN_OUT_QUEUE || out_ahead < SLOT_WIDTH'(i) ||
            !here)
    );
  end

  assert_request_path_inv_wait_shared: assert property (
      runs && place == IN_SHARED |-> s_eventually (place != IN_SHARED || !here)
  );

  assert_request_path_inv_wait_buffer: assert property (
      runs && place == IN_BUFFER |-> s_eventually (place != IN_BUFFER || !here)
  );

  assert_request_path_inv_wait_goes_out: assert property (
      runs && place == GOES_OUT |-> s_eventually (place != GOES_OUT || !here)
  );

  // Request never moves back, and only its answer ends it. The next one
  // with its tag may arrive at the same time.
  assert_request_path_inv_wait_order: assert property (
      ##1 $past(place) != NOWHERE && here && $past(here) |->
        place >= $past(place) || $past(answers)
  );

  assert_request_path_inv_wait_arrived: assert property (
      ##1 $past(place) == ARRIVED && here && $past(here) |->
        place != ARRIVED || $past(answers)
  );
  for (genvar p = 1; p < 8; p++) begin : g_place
    assert_request_path_inv_wait_moves_on: assert property (
        runs && place == place_t'(p) |->
          s_eventually (place > place_t'(p) || answers || !here)
    );
  end

  assert_request_path_inv_wait_rule: assert property (
      here && rule_waits != '0 |-> place != NOWHERE
  );

  assert_request_path_inv_wait_final: assert property (here && answers |-> rule_ends == '1);

  assert_request_path_inv_wait_over: assert property (
      runs && place != NOWHERE |-> s_eventually (answers || !here)
  );

  logic [CONTEXTS-1:0] all_with_registers;
  always_comb begin
    for (int i = 0; i < CONTEXTS; i++) begin
      all_with_registers[i] = with_registers(i);
    end
  end
  request_content_inv #(.FROM_LAYER(FROM_LAYER), .SLOTS(SLOTS),
    .CONTEXTS(CONTEXTS)) u_content (
    .clk, .rst, .path_right(all_right && rival_right),
    .in_queue(here && place == IN_QUEUE),
    .in_shared(here && place == IN_SHARED),
    .in_context(here && place == IN_CONTEXT),
    .in_buffer(here && place == IN_BUFFER),
    .in_out_queue(here && place == IN_OUT_QUEUE),
    .goes_out(here && place == GOES_OUT), .slot, .access_open, .other_asked,
    .watched_enables,
    .asks(asks && is_mine(ask_packet)), .ask_packet, .access_header,
    .access_data,
    .asking(access_asking), .answered(access_answered),
    .unsupported(access_unsupported), .error(access_error),
    .rdata(access_rdata), .arrives(here && place == ARRIVED), .arrive_packet,
    .queue_memory, .shared_memory, .context_pending, .context_ready,
    .context_with_registers(all_with_registers), .context_write,
    .context_is_64, .context_offset, .context_enables, .context_wdata,
    .context_header, .context_status, .context_rdata, .buffer_empty,
    .buffer_packet, .out_used, .out_memory, .sending, .send_beat, .send_rest,
    .sent, .pin_held);

  cover_request_path_inv_way_deep: cover property (here && place == IN_QUEUE &&
    queue_count > (SLOT_WIDTH + 1)'(1));

  cover_request_path_inv_way_round: cover property (
      here throughout (place == ARRIVED ##[1:$] place == GOES_OUT && answers)
  );

endmodule
