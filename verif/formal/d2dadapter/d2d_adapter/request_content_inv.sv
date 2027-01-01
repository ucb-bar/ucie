// Proof helpers for the content of the place where request_path_inv tracks the
// watched request. Before the registers it is the packet that arrived on the
// port, a context stores all relevant fields of it, and after the registers it
// is the completion that belongs to it.

module request_content_inv
  import sideband_packet_pkg::*, register_map_pkg::*;
#(
  // Requester, which is the Protocol Layer or the remote
  parameter bit FROM_LAYER = 1'b1,
  parameter int SLOTS = 32,
  parameter int CONTEXTS = 5,
  localparam int SLOT_WIDTH = $clog2(SLOTS)
) (
  input logic clk,
  input logic rst,

  // Whether each place holds the request, and all facts of request_path_inv
  input logic path_right,
  input logic in_queue,
  input logic in_shared,
  input logic in_context,
  input logic in_buffer,
  input logic in_out_queue,
  input logic goes_out,
  input logic [SLOT_WIDTH-1:0] slot,

  // Request with the watched tag has arrived, and its packet
  input logic asks,
  input packet_t ask_packet,

  // Same request in the register checker, if it also has the watched byte
  // enables, and the answer of the registers
  input logic access_open,
  input logic other_asked,
  input logic [7:0] watched_enables,
  input serial_t access_header,
  input serial_t access_data,
  input logic asking,
  input logic answered,
  input logic unsupported,
  input logic error,
  input serial_t rdata,

  // Content of each place
  input logic arrives,
  input packet_t arrive_packet,
  input packet_t queue_memory [SLOTS],
  input packet_t shared_memory [2],
  input logic [CONTEXTS-1:0] context_pending,
  input logic [CONTEXTS-1:0] context_ready,
  input logic [CONTEXTS-1:0] context_with_registers,
  input logic [CONTEXTS-1:0] context_write,
  input logic [CONTEXTS-1:0] context_is_64,
  input logic [CONTEXTS-1:0][23:0] context_offset,
  input logic [CONTEXTS-1:0][7:0] context_enables,
  input logic [CONTEXTS-1:0][63:0] context_wdata,
  input logic [CONTEXTS-1:0][63:0] context_header,
  input logic [CONTEXTS-1:0][2:0] context_status,
  input logic [CONTEXTS-1:0][63:0] context_rdata,
  input logic buffer_empty,
  input packet_t buffer_packet,
  input logic [SLOTS-1:0] out_used,
  input packet_t out_memory [SLOTS],
  input logic sending,
  input logic [1:0] send_beat,
  input packet_t send_rest,
  input packet_t sent,
  input packet_t pin_held
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [2:0] SUCCESS = 3'b000, UNSUPPORTED = 3'b001,
    ABORT = 3'b100;
  localparam int LOW = SERIAL_BITS / 2;

  serial_t header, wdata;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {wdata, header} <= '0;
    else if (asks) {wdata, header} <= ask_packet;
  end
  wire known = access_open && !other_asked;
  wire [4:0] op = header[4:0];
  wire writes = op inside {OP_MEM_WRITE_32, OP_MEM_WRITE_64, OP_CFG_WRITE_32,
    OP_CFG_WRITE_64};
  wire is_64 = is_64_bit_request(op);
  wire serial_t meaning = without_reserved(header);

  // Same list as in register_access_props, for a request with any enables
  wire is_config = is_config_request(op);
  wire [2:0] from = header[31:29], to = header[58:56];
  wire may_ask = FROM_LAYER ? from == ID_PROTOCOL :
    from inside {ID_ADAPTER, ID_PHY};
  wire is_for_us = FROM_LAYER ? to inside {ID_ADAPTER, ID_PHY} : to[2];
  wire refused = header[5] || !may_ask || !is_for_us ||
    !(op inside {OP_MEM_READ_32, OP_MEM_READ_64, OP_CFG_READ_32,
                 OP_CFG_READ_64} || writes) ||
    !in_map(is_config, is_64, meaning[55:32]);
  wire [2:0] their_status = error ? ABORT :
    unsupported ? UNSUPPORTED : SUCCESS;

  function automatic logic is_status(logic [2:0] s);
    return s inside {SUCCESS, UNSUPPORTED, ABORT};
  endfunction

  // Rules for every completion, whatever it answers. One for the remote
  // comes from the Adapter and returns a credit, and one for the local Protocol
  // Layer has 0 in all of these fields.
  function automatic logic is_clean(packet_t p);
    logic away;
    away = p[58];
    return !is_completion(opcode(p)) ||
      {p[60:59], p[55:35], p[28:27], p[13:5]} == '0 && is_status(status(p)) &&
      dstid(p) == (away ? ID_REMOTE_ADAPTER : ID_PROTOCOL) &&
      srcid(p) == (away ? ID_ADAPTER : ID_PROTOCOL) &&
      credit_return(p) == away &&
      (opcode(p) != OP_COMPLETION_32 || p[PACKET_BITS-1 -: LOW] == '0);
  endfunction
  function automatic logic is_clean_here(packet_t p);
    return is_clean(p) && (!is_completion(opcode(p)) || p[58] == !FROM_LAYER);
  endfunction
  function automatic logic is_its_answer(packet_t p);
    logic [2:0] s;
    serial_t d;
    s = status(p);
    d = data(p);
    if (!is_completion(opcode(p)) || byte_enables(p) != header[21:14]) begin
      return 1'b0;
    end
    if (s != SUCCESS && (opcode(p) != OP_COMPLETION_64 || d != header)) begin
      return 1'b0;
    end
    if (refused) return s == UNSUPPORTED;
    if (s == SUCCESS && opcode(p) != (writes ? OP_COMPLETION : is_64 ?
        OP_COMPLETION_64 : OP_COMPLETION_32)) return 1'b0;
    if (!known) return 1'b1;
    return answered && s == their_status && (s != SUCCESS || writes ||
      (is_64 ? d == rdata : d[LOW-1:0] == rdata[LOW-1:0]));
  endfunction

  // Whole packet that is being sent, made of the words already sent and the
  // rest
  localparam packet_t ALL = '1;
  wire completes = sending && is_completion(opcode(sent));
  wire packet_t gone = ~(ALL << (LOW * send_beat));
  wire packet_t whole = pin_held & gone | send_rest << (LOW * send_beat);

  typedef struct packed {
    logic [SLOTS-1:0] queue, out_queue, out_clean;
    logic [CONTEXTS-1:0] kept, waits, asks, has, status_real;
    logic [1:0] shared;
    logic buffer, buffer_clean, sent, sent_clean, same, asks_there;
    logic third, third_out, fourth, parity;
  } facts_t;
  facts_t right;
  always_comb begin
    for (int i = 0; i < SLOTS; i++) begin
      right.queue[i] = !(in_queue && slot == SLOT_WIDTH'(i)) ||
        queue_memory[i] == {wdata, header};
      right.out_queue[i] = !(in_out_queue && slot == SLOT_WIDTH'(i)) ||
        is_its_answer(out_memory[i]);
      right.out_clean[i] = !out_used[i] || is_clean_here(out_memory[i]);
    end
    for (int i = 0; i < 2; i++) begin
      right.shared[i] = !(in_shared && slot[0] == 1'(i)) ||
        shared_memory[i] == {wdata, header};
    end
    for (int i = 0; i < CONTEXTS; i++) begin
      automatic logic here = in_context && slot == SLOT_WIDTH'(i);
      right.kept[i] = !here || context_header[i] == header &&
        context_enables[i] == header[21:14] && context_wdata[i] == wdata &&
        (refused || context_write[i] == writes && context_is_64[i] == is_64 &&
          context_offset[i] == offset_of(is_config, meaning[55:32]));
      right.waits[i] = !(here && context_pending[i]) || !refused;
      right.asks[i] = !(here && context_with_registers[i]) ||
        !refused && (!known || asking);

      // Register has no reset, so its value has no meaning before there is
      // an answer
      right.status_real[i] = !context_ready[i] || is_status(context_status[i]);
      right.has[i] = !(here && context_ready[i]) ||
        (refused ? context_status[i] == UNSUPPORTED : !known ||
          answered && context_status[i] == their_status &&
          context_rdata[i] == rdata);
    end
    right.buffer = !in_buffer || is_its_answer(buffer_packet);
    right.buffer_clean = buffer_empty || is_clean(buffer_packet);
    right.sent = !goes_out || is_its_answer(sent);
    right.sent_clean = !sending || is_clean_here(sent);
    right.same = !access_open ||
      {access_data, access_header} == {wdata, header} &&
        header[21:14] == watched_enables;

    // Checker waits for the registers only while they have the request
    right.asks_there = !asking || other_asked || access_open && in_context &&
      slot < SLOT_WIDTH'(CONTEXTS) && context_with_registers[slot];

    // Data words, as the facts of request_path_inv cover the header words.
    // Only for completions, as a short write of the Adapter has its padding
    // cleared here.
    unique case (send_beat)
      2'd0: right.third = data(sent) == send_rest[2*LOW +: SERIAL_BITS];
      2'd1: right.third = data(sent) == send_rest[LOW +: SERIAL_BITS];
      2'd2: right.third = data(sent) == send_rest[0 +: SERIAL_BITS];
      2'd3: right.third = 1'b1;
    endcase
    right.third |= !completes;
    right.third_out = !completes || send_beat != 2'd3 ||
      pin_held[SERIAL_BITS +: LOW] == sent[SERIAL_BITS +: LOW];
    right.fourth = !completes || send_beat != 2'd3 ||
      send_rest[LOW-1:0] == sent[SERIAL_BITS + LOW +: LOW];
    right.parity = !completes || parity_good(whole);
  end

  // Arriving packet moves to its place a clock later
  assert_request_content_inv_content_arrives: assert property (
      arrives |-> arrive_packet == {wdata, header}
  );
  wire all_right = &right;

  assert_request_content_inv_content_all: assert property (all_right && path_right);
  for (genvar i = 0; i < $bits(facts_t); i++) begin : g_right
    // From any state in which all facts hold, each one also holds a clock later
    assert_request_content_inv_content_stays: assert property (
        all_right && path_right |=> right[i]
    );

    assert_request_content_inv_content_right: assert property (right[i]);
  end

  cover_request_content_inv_content_read: cover property (
      known && goes_out && answered && !writes && status(sent) == SUCCESS
  );

endmodule
