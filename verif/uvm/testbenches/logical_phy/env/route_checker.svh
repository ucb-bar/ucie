`uvm_analysis_imp_decl(_above)

typedef class forwarding_checker;
typedef class broken_message_checker;

// Source and destination of messages and completions have a few defined
// codes, and "other encodings are reserved". A packet with another code has to
// set the status bit of its side and must not be forwarded. A packet from the
// link also ends the link. A register request with such a source is refused
// with a response instead, so it isn't checked here.
//
// In RESET, and in SBINIT until its own first message, the design searches for
// patterns. Such a message need not be reported at that time, but it must not
// have an effect either
class route_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_above #(sideband_packet, route_checker) above_imp;

  // Spec defines no time limit. The PHY needs no other component for either
  // action
  localparam realtime TIME_TO_SHOW = 100ns;
  localparam realtime TIME_TO_END = 300ns;

  // Packet from the local Adapter waits for its turn. Two packets of other
  // kinds with the longest gap in them may precede it
  localparam realtime LONGEST_TURN =
      2 * (remote_choices::HEADER_GAP_MOST + 128) * 1.25ns;

  // Packets of the local Adapter in transmission to the remote
  forwarding_checker to_remote;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  int unsigned invalid_routes_from_adapter;
  int unsigned invalid_routes_from_remote;

  // Packets that arrived with the status bit at 0, by the side that sent them.
  // The bit is sticky, so it isn't conclusive for the following packets
  int unsigned bits_judged[2];
  int unsigned packets_sent_after[2];

  // At least one packet must be checked for a side that sends such packets
  // intentionally
  bit needs_judged[2];

  local virtual control_if control_vif;
  early_request_watch early;
  local virtual rdi_if rdi_vif;

  // Since the last reset. The status bits stay until then
  local bit had_invalid_route_above;
  local bit had_invalid_route_below;

  // Since the last RESET of the design
  local bit carries_packets;
  local bit has_received_start;

  // From SBINIT to MBINIT or RESET
  local bit is_in_sbinit;
  local int unsigned link_ends;
  local int unsigned not_judged;

  // Requests of the remote with an undefined route, and the valid ones that
  // wait for their response
  local bit is_void[sideband_msg_e];
  local int unsigned good_requests[sideband_msg_e];

  // Packets with an undefined route from the Adapter that aren't in the error
  // log yet
  local int unsigned unlogged[$];

  // Latest packets with an undefined route, by the side that sent them
  localparam int unsigned PACKETS_KEPT = 16;
  typedef bit [127:0] contents_t;
  local contents_t invalid_route_packets[2][$];

  `uvm_component_utils(route_checker)

  covergroup routes with function sample(bit is_from_above, bit is_completion,
                                         bit [2:0] source,
                                         bit [2:0] destination,
                                         logic [3:0] link_state);
    option.per_instance = 1;
    option.comment = "SB-ID-01, undefined codes";
    side: coverpoint is_from_above;
    kind: coverpoint is_completion;
    undefined_source: coverpoint source {bins codes[] = {0, [4:7]};}
    local_destination: coverpoint destination {bins codes[] = {[0:3]};}
    in_training: coverpoint link_state {
      bins start = {1};
      bins training = {[2:4]};
      bins active = {5};
    }
    kinds: cross side, kind;
    sources: cross side, undefined_source;
    destinations: cross side, local_destination;
    states: cross side, in_training;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    above_imp = new("above_imp", this);
    routes = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif)
        || !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "an interface of the testbench is missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      watch_bit(0);
      watch_bit(1);
      forever begin
        @(control_vif.link_state);
        if (control_vif.link_state === SBINIT_CODE) is_in_sbinit = 1;
        else if (control_vif.link_state !== TRAINERROR_CODE) is_in_sbinit = 0;
        if (control_vif.link_state === RESET_CODE) begin
          carries_packets = 0;
          has_received_start = 0;
          is_void.delete();
          good_requests.delete();
          link_ends++;
        end
      end
      forever begin
        @(posedge control_vif.reset);
        had_invalid_route_above = 0;
        had_invalid_route_below = 0;
      end
    join
  endtask

  // Before the end of SBINIT the sideband has no packets for the Adapter, so
  // the design accepts only those for the PHY. The same applies to a TRAINERROR
  // that was entered from SBINIT
  function bit is_misrouted(sideband_packet packet);
    return has_invalid_route(packet) ||
           is_in_sbinit && packet.direction == SidebandDirectionFromRemote &&
           is_message(packet.opcode) &&
           packet.destination[1:0] != 2'(SidebandLayerPhy);
  endfunction

  // Register request is for the PHY itself or for the other die
  static function bit has_invalid_route(sideband_packet packet);
    if (!is_message(packet.opcode) && !is_completion(packet.opcode)) return 0;
    if (!packet.destination[2]) return 1;
    return !(packet.source inside {[1:3]});
  endfunction

  // Receives the packets of the link
  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern || is_unreadable(t)) return;
    if (t.direction == SidebandDirectionToRemote) begin
      carries_packets = 1;
      judge_local_test(t);
      judge_way_out(t, 1);
      judge_start(t);
      judge_answer(t);
      return;
    end
    if (!is_misrouted(t)) begin
      forget(t, 0);
      if (is_message(t.opcode)) good_requests[t.message]++;
      if (t.message == SidebandMsgSbInitOutOfReset) has_received_start = 1;
      return;
    end
    had_invalid_route_below = 1;
    keep(t, 0);
    if (is_message(t.opcode)) is_void[t.message] = 1;
    if (control_vif.link_state === RESET_CODE || !carries_packets) return;
    invalid_routes_from_remote++;
    note(t, 0);
    fork
      judge_bit(t.convert2string(), 0, status_bit(0) === 1);
      judge_end(t.convert2string());
    join_none
  endfunction

  // Received over RDI. The responses of the local die leave both fields
  // reserved
  virtual function void write_above(sideband_packet t);
    if (t.direction == SidebandDirectionFromRemote) begin
      if (!is_completion(t.opcode)) judge_local_test(t);
      judge_way_out(t, 0);
      return;
    end

    // Route of a broken packet is unreliable
    if (is_unreadable(t)) return;
    if (!has_invalid_route(t)) begin
      forget(t, 1);
      return;
    end
    keep(t, 1);
    invalid_routes_from_adapter++;
    unlogged.push_back(invalid_routes_from_adapter);
    had_invalid_route_above = 1;
    note(t, 1);
    fork
      judge_in_turn(t, to_remote.last_before(t), invalid_routes_from_adapter);
    join_none
  endfunction

  // Error without a reason on the link belongs to the oldest packet of the
  // Adapter
  function bit takes_error();
    if (unlogged.size() == 0) return 0;
    void'(unlogged.pop_front());
    return 1;
  endfunction

  local function void note(sideband_packet t, bit is_from_above);
    routes.sample(is_from_above, is_completion(t.opcode), t.source,
                  t.destination, control_vif.link_state);
  endfunction

  local static function contents_t contents_of(sideband_packet t);
    return {t.header_seen, carries_data(t.opcode) ? t.data : 64'd0};
  endfunction

  local function void keep(sideband_packet t, bit is_from_above);
    invalid_route_packets[is_from_above].push_back(contents_of(t));
    if (invalid_route_packets[is_from_above].size() > PACKETS_KEPT)
      void'(invalid_route_packets[is_from_above].pop_front());
  endfunction

  // Packet with an undefined destination in SBINIT may become valid when it
  // is repeated later
  local function void forget(sideband_packet t, bit is_from_above);
    foreach (invalid_route_packets[is_from_above][i])
      if (invalid_route_packets[is_from_above][i] == contents_of(t)) begin
        invalid_route_packets[is_from_above].delete(i);
        return;
      end
  endfunction

  // Packet with an undefined route is never forwarded, regardless of its
  // source
  local function void judge_way_out(sideband_packet t, bit is_from_above);
    foreach (invalid_route_packets[is_from_above][i])
      if (invalid_route_packets[is_from_above][i] == contents_of(t)) begin
        `uvm_error("invalid_route_not_forwarded", $sformatf(
            "expected nothing of a packet with a bad route, actual %s",
            t.convert2string()))
        return;
      end
  endfunction

  local function void judge_local_test(sideband_packet t);
    if (has_invalid_route(t))
      `uvm_error("local_route_defined", $sformatf(
          "expected a source and a destination with a meaning, actual 0b%b, 0b%b",
          t.source, t.destination))
  endfunction

  // "If {SBINIT Out of Reset} sideband message detection is successful"
  local function void judge_start(sideband_packet t);
    if (t.message == SidebandMsgSbInitDoneReq && !has_received_start)
      `uvm_error("invalid_start_pattern_ignored", $sformatf(
          "expected a good %s before %s, actual none",
          "{SBINIT Out of Reset}", t.convert2string()))
  endfunction

  local function void judge_answer(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    foreach (is_void[request])
      if (messages.is_request(request) &&
          messages.answers(t.message, request) &&
          good_requests[request] == 0)
        `uvm_error("invalid_route_gets_no_resp", $sformatf(
            "expected no response to %s with a bad route, actual %s",
            request.name(), t.convert2string()))
    foreach (good_requests[request])
      if (good_requests[request] > 0 && messages.is_request(request) &&
          messages.answers(t.message, request)) good_requests[request]--;
  endfunction

  local function logic status_bit(bit is_from_above);
    return is_from_above ? control_vif.has_invalid_route_above :
                           control_vif.has_invalid_route_below;
  endfunction

  // End of the link removes the packets before it, so the time to send this
  // one is then unknown
  local task judge_in_turn(sideband_packet packet, sideband_packet last,
                           int unsigned number);
    int unsigned ends_seen = link_ends;
    bit was_set = status_bit(1) === 1;
    while (last != null && to_remote.is_under_way(last)) @(control_vif.clock);
    #(LONGEST_TURN);
    if (link_ends == ends_seen) begin
      judge_bit(packet.convert2string(), 1, was_set);
      #(broken_message_checker::LONGEST_PACKET);
    end
    else not_judged++;
    foreach (unlogged[i])
      if (unlogged[i] == number) begin
        unlogged.delete(i);
        if (link_ends == ends_seen)
          `uvm_error("invalid_route_logged", $sformatf(
              "expected an entry in the error log for %s, actual none",
              packet.convert2string()))
        return;
      end
  endtask

  local task judge_bit(string packet, bit is_from_above, bit was_set);
    #(TIME_TO_SHOW);
    judging_log::note(get_name());
    if (was_set) packets_sent_after[is_from_above]++;
    else bits_judged[is_from_above]++;
    if (status_bit(is_from_above) !== 1)
      `uvm_error("invalid_route_reported_on_rdi", $sformatf(
          "expected the status bit for %s, actual 0", packet))
  endtask

  local task watch_bit(bit is_from_above);
    bit was_set;
    forever begin
      bit is_set;
      @(control_vif.cb);
      is_set = (is_from_above ? control_vif.cb.has_invalid_route_above :
                                control_vif.cb.has_invalid_route_below) === 1;
      if (is_set && !was_set && control_vif.cb.reset === 0 &&
          !(is_from_above ? had_invalid_route_above :
                            had_invalid_route_below || early.explains_bit($realtime)))
        `uvm_error("invalid_route_report_has_cause", $sformatf(
            "expected no packet with a bad route from %s, actual a status bit",
            is_from_above ? "the local Adapter" : "the remote"))
      was_set = is_set;
    end
  endtask

  local task judge_end(string packet);
    #(TIME_TO_END);
    if (rdi_vif.reset === 0 && !(rdi_vif.pl_state_sts inside {StatusLinkError}))
      `uvm_error("invalid_route_ends_link", $sformatf(
          "expected LinkError after %s, actual %s", packet,
          state_status_e'(rdi_vif.pl_state_sts)))
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    foreach (bits_judged[is_from_above])
      if (needs_judged[is_from_above] && bits_judged[is_from_above] == 0)
        `uvm_error("invalid_routes_checked", $sformatf(
            "expected a status bit checked for %s, actual none",
            is_from_above ? "the local Adapter" : "the remote"))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("invalid_routes", $sformatf(
        {"%0d from the local Adapter, status bit checked for %0d, set before for ",
         "%0d, not checked as the link ended for %0d"}, invalid_routes_from_adapter,
        bits_judged[1], packets_sent_after[1], not_judged), UVM_LOW)
    `uvm_info("invalid_routes", $sformatf(
        "%0d from the remote, status bit checked for %0d, set before for %0d",
        invalid_routes_from_remote, bits_judged[0], packets_sent_after[0]), UVM_LOW)
  endfunction
endclass
