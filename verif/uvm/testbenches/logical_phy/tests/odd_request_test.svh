class odd_request_sequence extends sideband_register_sequence;
  localparam int unsigned FABRIC_PERCENT = 30;
  localparam int unsigned FROM_NOBODY_PERCENT = 20;
  localparam int unsigned RESERVED_PERCENT = 20;

  `uvm_object_utils(odd_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = super.make_request(free_tag);
    bit [2:0] source = SidebandLayerAdapter;
    if (!is_configuration_access(packet.opcode) && happens(FABRIC_PERCENT))
      packet.set_dms_opcode();
    else if (happens(FROM_NOBODY_PERCENT)) source = $urandom_range(7, 4);
    packet.set_fixed_route(source, REMOTE_DESTINATION | $urandom_range(3));
    if (happens(RESERVED_PERCENT)) packet.error = SidebandErrorReservedFieldSet;
    return packet;
  endfunction
endclass

// Request without a valid destination. The local Adapter's completion has no
// route back to the remote in this testbench, so no thread waits for it
class lost_request_sequence extends odd_request_sequence;
  `uvm_object_utils(lost_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    bit [4:0] free_tag;
    bit [2:0] nobody;
    sideband_packet packet;
    p_sequencer.reserve_access(free_tag);
    packet = make_request(free_tag);
    if (!std::randomize(nobody) with {
      !nobody[2];
      nobody != SidebandLayerPhy;
    })
      `uvm_fatal("randomize_failed", "no legal value of nobody")
    packet.location = p_sequencer.cfg.access_location;
    packet.set_fixed_route(SidebandLayerAdapter, nobody);
    send_packet(packet);
  endtask
endclass

class odd_request_watch extends uvm_component;
  uvm_analysis_imp_arriving #(sideband_packet, odd_request_watch) arriving_imp;
  uvm_analysis_imp_leaving #(sideband_packet, odd_request_watch) leaving_imp;

  typedef enum int {
    InvalidReqFabricRead32, InvalidReqFabricWrite32, InvalidReqFabricRead64,
        InvalidReqFabricWrite64,
    InvalidReqReservedSource, InvalidReqReservedDestination
  } invalid_req_e;

  // Normal packet after one of these requests has to be located correctly
  localparam realtime LEAST_GAP = 32 * 1.25ns;
  localparam realtime TOLERANCE = 2.5ns;

  int unsigned sent;
  int unsigned handed_on;
  int unsigned normal_delay_after;

  local sideband_packet open[$];
  local invalid_req_e last_flaw;
  local bit was_undefined_message;
  local realtime last_end;
  local sideband_packet awaited;

  // Requests of the remote without a completion. The shared rule excludes
  // requests for a fabric
  local bit is_undefined_kind[bit [4:0]];

  `uvm_component_utils(odd_request_watch)

  // Correct requests count as well, because each of these values has to be
  // ignored
  covergroup reserved_routes with function sample(bit [2:0] destination,
                                                  bit is_undefined_kind);
    option.per_instance = 1;
    option.comment = "SB-ID-01, reserved bits of a destination";
    low_bits: coverpoint destination[1:0] iff (destination[2]);
    kind: coverpoint is_undefined_kind;
    both: cross low_bits, kind;
  endgroup

  covergroup requests with function sample(invalid_req_e flaw, bit is_followed);
    option.per_instance = 1;
    option.comment = "SB-ID-01, odd requests that came through";
    kind: coverpoint flaw;
    next_one: coverpoint is_followed {
      bins arrives_as_well = {1};
    }
    both: cross kind, next_one;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    arriving_imp = new("arriving_imp", this);
    leaving_imp = new("leaving_imp", this);
    requests = new();
    reserved_routes = new();
  endfunction

  virtual function void write_arriving(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionToRemote) begin
      if (is_completion(t.opcode) && !t.is_stall()) judge_answer(t);
      return;
    end
    if (is_register_request(t.opcode)) is_undefined_kind[t.tag] = t.is_broken_request();
    if (was_undefined_message && !t.is_broken_request() &&
        t.start_time - last_end <= LEAST_GAP + TOLERANCE) awaited = t;
    was_undefined_message = t.is_broken_request();
    last_end = $realtime;
    if (!was_undefined_message) return;
    last_flaw = flaw_of(t);
    sent++;
    open.push_back(t);
  endfunction

  local function void judge_answer(sideband_packet t);
    if (!is_undefined_kind.exists(t.tag))
      `uvm_error("resp_has_req", $sformatf(
          "expected the tag of an open request, actual %s",
          t.convert2string()))
    else if (is_undefined_kind[t.tag] && t.status != SidebandStatusUnsupportedRequest)
      `uvm_error("undefined_req_refused", $sformatf(
          "expected SidebandStatusUnsupportedRequest, actual %s", t.convert2string()))
    is_undefined_kind.delete(t.tag);
  endfunction

  virtual function void write_leaving(sideband_packet t);
    if (t.direction != SidebandDirectionFromRemote) return;
    if (is_register_request(t.opcode) || is_dms_request(t.opcode))
      reserved_routes.sample(t.destination, t.is_broken_request());
    if (!t.is_broken_request()) begin
      if (awaited == null || !is_same(t, awaited)) return;
      normal_delay_after++;
      requests.sample(last_flaw, 1);
      awaited = null;
      return;
    end
    if (open.size() == 0 || !is_same(t, open[0])) begin
      `uvm_error("undefined_req_forwarded", $sformatf(
          "expected %s, actual %s", open.size() == 0 ? "none" :
                                    open[0].convert2string(),
          t.convert2string()))
      return;
    end
    void'(open.pop_front());
    handed_on++;
    requests.sample(flaw_of(t), 0);
  endfunction

  local function invalid_req_e flaw_of(sideband_packet t);
    case (t.opcode)
      SidebandOpcodeDmsRead32:  return InvalidReqFabricRead32;
      SidebandOpcodeDmsWrite32: return InvalidReqFabricWrite32;
      SidebandOpcodeDmsRead64:  return InvalidReqFabricRead64;
      SidebandOpcodeDmsWrite64: return InvalidReqFabricWrite64;
      default:                  ;
    endcase
    return t.has_undefined_source() ? InvalidReqReservedSource : InvalidReqReservedDestination;
  endfunction

  local function bit is_same(sideband_packet a, sideband_packet b);
    return a.header_seen == b.header_seen && a.data_seen == b.data_seen;
  endfunction
endclass

// Requests of the remote's Adapter that can't be served. They address a
// management fabric, whose opcodes "never target the remote link partner", have
// an undefined source or destination, or violate another rule for a field. Each
// has a known length, so its header isn't broken and the next packet can be
// located. The PHY has to forward it to the Adapter, which refuses it. The spec
// doesn't state this. It is a contract of this design. The low bits of the
// destination are reserved in all of them, so any value there has no effect
class odd_request_test extends link_up_test;
  localparam int unsigned ROUNDS = 3;
  localparam int unsigned ACCESSES = 32;

  // Maximum that the credits allow
  localparam int unsigned LOST_REQUESTS = 3;
  localparam realtime TIME_TO_PASS = 1us;
  localparam string KINDS[] = '{"SidebandOpcodeMemory",
                                 "SidebandOpcodeConfiguration"};

  local odd_request_watch watch;

  `uvm_component_utils(odd_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.sideband.error_injection_enabled = 1;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = odd_request_watch::type_id::create("watch", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.packet_port.connect(watch.arriving_imp);
    env.adapter.packet_port.connect(watch.leaving_imp);
  endfunction

  virtual task run_stimulus();
    allow_undefined_requests();
    super.run_stimulus();
    repeat (ROUNDS) begin
      request_registers();
      exchange_data();
    end
    repeat (LOST_REQUESTS) begin
      lost_request_sequence lost =
          lost_request_sequence::type_id::create("lost");
      lost.start(env.sideband.sequencer);
      #(TIME_TO_PASS);
    end
    exchange_data();
    if (control_vif.had_parity_error !== 0 || watch.handed_on != watch.sent ||
        rdi_vif.pl_state_sts !== StatusActive)
      `uvm_error("undefined_req_forwarded", $sformatf(
          "expected all %0d and no error, actual %0d, error 0b%b, state %h",
          watch.sent, watch.handed_on, control_vif.had_parity_error,
          rdi_vif.pl_state_sts))
    if (watch.normal_delay_after == 0)
      `uvm_error("packet_after_undefined_one",
                 "expected a normal packet directly after one, actual none")
    `uvm_info("undefined_reqs", $sformatf("%0d, %0d with a packet after",
                                           watch.sent, watch.normal_delay_after),
              UVM_LOW)
  endtask

  // Shared rules check the remote as well, and don't cover the completion
  // of such a request. The watch has a separate rule for these
  local function void allow_undefined_requests();
    sideband_opcode_e requests[] = '{SidebandOpcodeDmsRead32, SidebandOpcodeDmsWrite32,
                                     SidebandOpcodeDmsRead64,
                                     SidebandOpcodeDmsWrite64};
    foreach (requests[i])
      expected_fault_catcher::allow("sideband_packet_opcode_supported",
          $sformatf("expected an opcode in scope, actual 0b%05b", requests[i]));
    routed_packet_sequence::allow_invalid_routes();

    // Local Adapter sends no request here, so its completions are still
    // checked
    foreach (KINDS[i])
      expected_fault_catcher::allow("sideband_packet_reserved_fields_zero", {
          "expected reserved bits zero, actual header *, ", KINDS[i]});
    expected_fault_catcher::allow("sideband_link_completion_has_request",
        "SidebandDirectionToRemote expected the tag of an open request");
  endfunction

  local task request_registers();
    odd_request_sequence access =
        odd_request_sequence::type_id::create("access");
    if (!access.randomize() with {accesses == ACCESSES;})
      `uvm_fatal("randomize_failed", "accesses")
    access.start(env.sideband.sequencer);
  endtask
endclass
