// Compares the register requests that one die sends over the sideband with the
// completions it receives, and measures the delay of both. A request waits from
// the write of the mailbox's trigger to its first bit on the wire. A completion
// waits from the last bit of the request to its own first bit.
class reg_access_checker extends uvm_subscriber #(tl_seq_item);
  uvm_analysis_imp_packet_out #(sb_packet, reg_access_checker)
    packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, reg_access_checker)
    packet_in_export;

  // Address at which software writes the trigger, which is bit 0 of the word
  uvm_reg_addr_t trigger_address;

  local bit      triggered;
  local realtime triggered_at;

  // Requests without a completion, by tag, with the time of their last bit
  local sb_packet waiting [bit [4:0]];
  local realtime  sent_at [bit [4:0]];

  // Requests lost in a reset, whose completions can still arrive
  local bit       lost [bit [4:0]];

  // Requests that a test sends on the wire directly, without a trigger
  logic [63:0] injected [$];
  local bit    by_test  [bit [4:0]];

  // Data of each successful read by software. A test repeats only reads of
  // registers that don't change.
  local logic [63:0] answers          [logic [63:0]];
  local realtime     request_waits    [$];
  local realtime     completion_waits [$];

  // Number of completions that were compared with their request
  int unsigned judged;

  sb_packet    last_request;

  // Last request the remote refused, and how many it refused
  logic [63:0] refused_header;
  int unsigned refused;

  // Bits of the next request that a test changes on the wire and restores in
  // its answer
  logic [63:0] edited = '0;

  `uvm_component_utils(reg_access_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  // Requests of software at the register port
  function void write(tl_seq_item t);
    if (!t.is_write() || t.address != trigger_address) return;
    if (!t.mask[0] || !t.data[0]) return;
    if (triggered)
      `uvm_error("reg_order_trigger",
        "expected the request before the next trigger")
    triggered    = 1;
    triggered_at = t.start_time;
  endfunction

  // Die whose controller is reset loses its accesses in progress. An answer
  // that still arrives for one of them belongs to no newer request. The remote
  // may have been about to answer, unless the link was down.
  function void forget_all(bit may_answer = 1);
    triggered = 0;
    if (may_answer) foreach (waiting[tag]) lost[tag] = 1;
    waiting.delete();
    sent_at.delete();
  endfunction

  // Remote's controller was reset, which also removed the requests that it
  // hadn't answered
  function void forget_unanswered();
    waiting.delete();
    sent_at.delete();
  endfunction

  function bit is_busy();
    return triggered || waiting.size() > 0;
  endfunction

  // This die ended the access without a request
  function void note_kept_back();
    triggered = 0;
  endfunction

  function void write_packet_out(sb_packet packet);
    if (!packet.is_request()) return;
    check_parity(packet);
    by_test[packet.tag()] = injected.size() > 0 &&
                            packet.header == injected[0];
    if (by_test[packet.tag()]) void'(injected.pop_front());
    else begin
      if (triggered) request_waits.push_back(packet.start_time - triggered_at);
      else `uvm_error("reg_order_request",
        "expected no request without a trigger")
      triggered = 0;
    end
    if (waiting.exists(packet.tag()))
      `uvm_error("reg_tag", $sformatf(
        "expected a tag that is free, actual %0d again", packet.tag()))
    last_request          = packet;
    waiting[packet.tag()] = packet;
    lost.delete(packet.tag());
    sent_at[packet.tag()] = $realtime;
  endfunction

  function void write_packet_in(sb_packet packet);
    bit [4:0] tag = packet.tag();
    if (!packet.is_completion()) return;
    check_parity(packet);
    if (lost.exists(tag)) begin
      lost.delete(tag);
      return;
    end
    if (!waiting.exists(tag)) begin
      `uvm_error("reg_order_completion", $sformatf(
        "expected no completion with tag %0d, no request has it", tag))
      return;
    end
    completion_waits.push_back(packet.start_time - sent_at[tag]);

    // Stall only announces that the answer comes later
    if (packet.status() == sb_packet::STALL) sent_at[tag] = $realtime;
    else begin
      check_form(waiting[tag], packet);
      check_refused(waiting[tag], packet);
      check_answer(waiting[tag], packet);
      judged++;
      waiting.delete(tag);
    end
  endfunction

  local function void check_parity(sb_packet packet);
    if (!packet.parity_ok())
      `uvm_error("reg_parity", $sformatf(
        "expected even parity, got header 0x%0h with data 0x%0h", packet.header,
        packet.data))
  endfunction

  // Spec names two requests that are always refused
  local function void check_refused(sb_packet request, sb_packet packet);
    bit reserved = request.is_config() ?
                   !(request.locator() inside {4'h0, 4'hf}) :
                   !(request.locator() inside {[4'h0:4'h3], 4'hf});
    if (packet.status() == sb_packet::UNSUPPORTED) begin
      refused++;
      refused_header = request.header ^ edited;
    end else if (reserved || request.poisoned())
      `uvm_error("reg_refuse", $sformatf(
        "expected Unsupported Request for header 0x%0h, got status %b",
        request.header, packet.status()))
  endfunction

  // Repeated read has to succeed and to return the same data
  local function void check_answer(sb_packet request, sb_packet packet);
    logic [63:0] expected_access = asks_for(request.header);
    if (request.has_data()) return;
    if (!by_test[request.tag()]) begin
      if (packet.status() == sb_packet::SUCCESS) answers[expected_access] = packet.data;
      return;
    end
    if (packet.status() != sb_packet::SUCCESS || packet.data !== answers[expected_access])
      `uvm_error("reg_answer", $sformatf(
        "expected data 0x%0h for a repeated read of 0x%0h, actual 0x%0h with status %b",
        answers[expected_access], request.header, packet.data, packet.status()))
  endfunction

  // Returns a request without the fields that differ from one request to the
  // next
  static function logic [63:0] asks_for(logic [63:0] header);
    header[sb_packet::TAG_BIT +: 5] = '0;
    header[sb_packet::CP_BIT] = 0;
    header[sb_packet::DP_BIT] = 0;
    return header;
  endfunction

  // Read returns its data, and one that fails returns the request's header
  local function void check_form(sb_packet request, sb_packet packet);
    logic [4:0] wanted = sb_packet::OP_CPL;
    if (packet.status() != sb_packet::SUCCESS)
      wanted = sb_packet::OP_CPL_64;
    else if (!request.has_data())
      wanted = request.is_64() ? sb_packet::OP_CPL_64 : sb_packet::OP_CPL_32;
    if (packet.opcode() != wanted)
      `uvm_error("reg_form_opcode", $sformatf(
        "expected a completion with opcode %b for a request with %b, actual %b",
        wanted, request.opcode(), packet.opcode()))
    if (packet.byte_enables() != request.byte_enables())
      `uvm_error("reg_form_bytes", $sformatf(
        "expected the byte enables %b of the request back, actual %b",
        request.byte_enables(), packet.byte_enables()))
    if (packet.status() != sb_packet::SUCCESS &&
        packet.data != (request.header ^ edited))
      `uvm_error("reg_form_header", $sformatf(
        "expected the header 0x%0h of the request back, actual 0x%0h",
        request.header ^ edited, packet.data))
  endfunction

  function void report_waits(string while_what);
    if (request_waits.size() == 0) return;
    request_waits.sort();
    `uvm_info("reg_wait", $sformatf(
      "%0d requests while %s, a request waited %0.0f to %0.0f ns",
      request_waits.size(), while_what, request_waits[0] / 1ns,
      request_waits[$] / 1ns), UVM_LOW)
    request_waits.delete();

    // Run can end before the first completion
    if (completion_waits.size() == 0) return;
    completion_waits.sort();
    `uvm_info("reg_wait", $sformatf(
      "%0d completions while %s, a completion waited %0.0f to %0.0f ns",
      completion_waits.size(), while_what, completion_waits[0] / 1ns,
      completion_waits[$] / 1ns), UVM_LOW)
    completion_waits.delete();
  endfunction

  function void report_phase(uvm_phase phase);
    if (triggered)
      `uvm_error("reg_order_no_request",
        "the last trigger never made a request")
    foreach (waiting[tag])
      `uvm_error("reg_order_no_completion", $sformatf(
        "the request with tag %0d never got its completion", tag))
    report_waits("the run went on");
  endfunction
endclass
