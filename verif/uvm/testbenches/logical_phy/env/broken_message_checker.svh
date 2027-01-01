`uvm_analysis_imp_decl(_of_adapter)

// Message of the remote with wrong control or data parity has to be reported
// as a fatal packet and gets no response. "Receivers of sideband packets must
// check for Data or Control parity errors". The data parity of a message
// without data is 0. The pin for a fatal packet may report only packets with
// wrong parity or an undefined route, and the parity bit only packets with
// wrong parity.
//
// In TRAINERROR the link has already ended, and the spec requires no second end
// for a packet without a route.
//
// In RESET the design searches only for patterns. In SBINIT until the first
// message of the design only a broken {TRAINERROR Entry req} is checked,
// because any other word may be part of a pattern.
//
// "All Receivers associated with RDI and FDI must check" as well, so a broken
// packet of the local Adapter is a reason too, once for each of the two pins
class broken_message_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_of_adapter #(sideband_packet, broken_message_checker)
      adapter_imp;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // Wrong header is reported before its data arrives, which takes the longest
  // gap of the remote and 64 UI at 800 MT/s. The pin may rise some cycles after
  // the last bit
  localparam realtime LONGEST_PACKET =
      (remote_choices::HEADER_GAP_MOST + 64) * 1.25ns;
  localparam realtime TIME_TO_SHOW = 50ns;

  // Gap within 64 UI, which never occurs between the bits of a packet. The
  // spec doesn't define when a Receiver discards a partial packet, so this time
  // is much longer than a packet
  localparam realtime QUIET_TIME = 10ns;
  localparam realtime TIME_TO_TELL_CUT = 2us;
  localparam int unsigned PACKET_WORD_UI = 64;

  route_checker routes;
  early_request_watch early;
  adapter_edge_watch adapter_edges;
  remote_power power;

  // 64 UI that stopped on the wire or whose start the design missed, and
  // whether the received part matches the pattern
  event has_piece;
  bit is_piece_of_pattern;

  local virtual control_if control_vif;
  local virtual sideband_serial_if sideband_serial_vif;

  // Remote lost its power after a header, so the data of that header never
  // arrives
  local bit is_header_left;

  // Time at which the wires last became idle inside 64 UI
  local realtime cut_at = -1s;

  // Design left its reset during these 64 UI, so it misses their start
  local bit has_missed_start;
  local int unsigned bits;
  int unsigned cuts_seen;
  int unsigned words_reported;
  int unsigned header_errors_reported;
  int unsigned patterns_cut;

  // 1 if the word on the wires matches the remote's pattern so far
  local bit is_like_pattern;
  local event word_ended;

  // First word after a header without data, which shows that the data is
  // lost
  local realtime word_after_header_at = -1s;

  // Set from the first message of the design after the pattern until RESET
  local bit carries_packets;

  // Broken requests since RESET, and valid requests that still wait for a
  // response
  local bit is_message_corrupted_now[sideband_msg_e];
  local int good_requests[sideband_msg_e];
  local realtime shown_at = -1s;
  local realtime events[$];
  local realtime corruption_time = -1s;

  // End times of the remote's packets that no event has reported yet. Each
  // packet is the reason for one event at most
  local realtime unreported_corruptions[$];
  local realtime unreported_misroutes[$];

  // Time at which the design entered TRAINERROR
  local realtime ended_at;
  int unsigned routes_after_end;

  // Until its Receiver accepts packets the design evaluates each 64 UI
  // separately, so the header or the data of a valid message with data looks
  // broken. SBINIT has no such message. The remote sends one there only if the
  // design missed the end of SBINIT, so only tests that lose messages may set
  // this bit
  bit may_miss_messages;
  int unsigned errors_excused;

  // Last rise of the flags for a truncated packet and for an unconsumed message
  local realtime cut_flag_at = -1s;
  local realtime unread_flag_time = -1s;

  // How often the pin rose for each of its reasons
  stray_message_judge unexpected_messages = new();
  int unsigned unexpected_messages_seen[stray_message_e];
  int unsigned corruption_seen;
  int unsigned misrouted_seen;
  int unsigned from_above_seen;

  // Broken packets of the local Adapter that no event has reported yet
  local realtime corrupted_above_at = -1s;
  local int unsigned unreported_routes_above;
  int unsigned corrupted_above_seen;

  // Arrival time of each packet of the remote, whether it is a valid one with
  // data, and whether its destination is undefined
  typedef struct {
    realtime ended_at;
    bit is_good_with_data;
    stray_message_e unexpected_message;
  } arrival_s;
  local arrival_s arrivals[$];
  localparam int unsigned ARRIVALS_KEPT = 16;

  int unsigned undefined_seen;
  int unsigned undefined_judged;

  int unsigned messages_judged;
  int unsigned messages_not_judged;

  `uvm_component_utils(broken_message_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    adapter_imp = new("adapter_imp", this);
  endfunction

  virtual function void write_of_adapter(sideband_packet t);
    if (t.direction != SidebandDirectionToRemote || !is_unreadable(t)) return;
    corrupted_above_at = $realtime;
    unreported_routes_above++;
    fork
      judge_parity_bit(t.convert2string());
    join_none
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
    if (!uvm_config_db #(virtual sideband_serial_if)::get(
            this, "", "from_remote_vif", sideband_serial_vif))
      `uvm_fatal("missing_interface", "no sideband_serial_if named from_remote_vif")
  endfunction

  // Strobe runs without a gap through each 64 UI. The spec defines no
  // maximum gap between a header and its data, so there only a power loss
  // counts as truncation
  local task watch_strobe();
    bit is_data, expects_data;
    bit [4:0] opcode;
    forever begin
      bit is_error_silent = 0;
      if (bits == 0) @(posedge sideband_serial_vif.strobe);
      else if (expects_data) await_data(is_error_silent);
      else await_strobe(QUIET_TIME, is_error_silent);
      if (is_error_silent) begin
        if (bits < PACKET_WORD_UI) begin
          note_cut(is_data);
        end else if (expects_data) begin
          is_header_left = 1;
          if (takes_packets()) fork
            judge_left_header();
          join_none
        end
        bits = 0;
        expects_data = 0;
        continue;
      end
      if (bits inside {0, PACKET_WORD_UI}) begin
        bits = 0;
        is_like_pattern = 1;
        is_data = expects_data;
        expects_data = 0;
      end
      bits++;
      @(negedge sideband_serial_vif.strobe);
      if (!is_data && bits <= $bits(opcode)) opcode[bits-1] = sideband_serial_vif.data;
      is_like_pattern &= sideband_serial_vif.data === CLOCK_PATTERN[bits-1];
      if (bits < PACKET_WORD_UI) continue;
      if (is_header_left) begin
        word_after_header_at = $realtime;
        -> word_ended;
      end
      is_header_left = 0;
      expects_data = !is_data && carries_data(opcode);
      if (has_missed_start) begin
        cut_at = $realtime;
        is_piece_of_pattern = is_like_pattern;
        -> has_piece;
      end
      has_missed_start = 0;
    end
  endtask

  local task await_data(output bit is_training_abandoned);
    bit has_lost_power;
    fork
      begin
        fork
          @(posedge sideband_serial_vif.strobe);
          begin
            @(power.lost);
            has_lost_power = 1;
          end
        join_any
        disable fork;
      end
    join
    is_training_abandoned = has_lost_power;
  endtask

  local function bit takes_packets();
    return carries_packets && control_vif.reset === 0 &&
           !(control_vif.link_state inside {RESET_CODE, SBINIT_CODE,
                                        TRAINERROR_CODE});
  endfunction

  // Returns when the design no longer accepts packets
  local task await_end();
    while (takes_packets()) @(control_vif.link_state, control_vif.reset);
  endtask

  // Partial pattern of the remote isn't a packet, and every partial word that
  // matches the pattern counts as one. After a header any partial word is the
  // end of that packet
  local function void note_cut(bit is_data);
    bit is_packet = is_data || is_header_left || !is_like_pattern;
    cut_at = $realtime;
    is_piece_of_pattern = !is_packet;
    -> has_piece;
    if (is_header_left) -> word_ended;
    is_header_left = 0;
    if (takes_packets()) fork
      judge_cut(is_packet);
    join_none
  endfunction

  // Each packet that stopped on the wire is reported once. After the design
  // ended the link itself, the report is optional
  local task judge_cut(int unsigned wanted);
    realtime started_at = $realtime - QUIET_TIME;
    int unsigned above_before = routes.invalid_routes_from_adapter;
    bit has_ended;
    fork
      begin
        fork
          #(TIME_TO_TELL_CUT);
          begin
            await_end();
            has_ended = 1;
          end
        join_any
        disable fork;
      end
    join
    if (routes.invalid_routes_from_adapter != above_before) return;
    judge_count("word truncated", events_since(started_at),
                has_ended ? 0 : wanted, wanted);
    if (wanted == 0) patterns_cut++;
    else if (events_since(started_at) == 1) words_reported++;
  endtask

  // Duration of silence doesn't show that the data is lost. Only the first
  // word of the pattern of a restarted remote does
  local task judge_left_header();
    realtime started_at = $realtime;
    int unsigned above_before = routes.invalid_routes_from_adapter;
    bit has_word;
    fork
      begin
        fork
          @(word_ended) has_word = 1;
          await_end();
        join_any
        disable fork;
      end
    join
    if (routes.invalid_routes_from_adapter != above_before) return;
    judge_count("header before its data could come",
                events_since(started_at), 0, 0);

    // Partial word is checked as a truncated packet
    if (!has_word || word_after_header_at < $realtime) return;
    #(TIME_TO_SHOW);
    judge_count("header without data", events_since(started_at), 1, 1);
    header_errors_reported++;
  endtask

  local function int unsigned events_since(realtime start);
    foreach (events[i]) events_since += events[i] > start;
  endfunction

  local function void judge_count(string what, int unsigned count,
                                  int unsigned least, int unsigned most);
    if (!(count inside {[least:most]}))
      `uvm_error("lost_packet_reported_once", $sformatf(
          "expected %0d to %0d reports of a %s, actual %0d", least, most,
          what, count))
  endfunction

  local task await_strobe(realtime limit, output bit is_error_silent);
    bit has_ended;
    fork
      begin
        fork
          @(posedge sideband_serial_vif.strobe);
          begin
            #(limit);
            has_ended = 1;
          end
        join_any
        disable fork;
      end
    join
    is_error_silent = has_ended;
  endtask

  // Each of the two flags requires its own reason. The remote never exceeds its
  // credits
  local task watch_flags();
    fork
      forever begin
        @(posedge control_vif.has_unread_message iff control_vif.reset === 0);
        unread_flag_time = $realtime;
      end
      forever begin
        @(posedge control_vif.has_cut_packet iff control_vif.reset === 0);
        cut_flag_at = $realtime;
        if (!is_header_error_reported($realtime) &&
            $realtime > cut_at + TIME_TO_TELL_CUT)
          `uvm_error("truncated_packet_has_cause",
                     "expected a packet that stopped on the wire, actual none")
      end
      forever begin
        @(posedge control_vif.has_full_queue iff control_vif.reset === 0);
        `uvm_error("queue_has_space",
                   "expected room for each packet of the remote, actual none")
      end
    join
  endtask

  virtual task run_phase(uvm_phase phase);
    fork
      watch_strobe();
      watch_flags();
      forever begin
        @(negedge control_vif.reset);
        has_missed_start = bits inside {[1:PACKET_WORD_UI-1]};
      end
      forever begin
        @(control_vif.link_state);
        if (control_vif.link_state === TRAINERROR_CODE) ended_at = $realtime;
        if (control_vif.link_state === SBINIT_CODE) unexpected_messages.end_allowance();
        if (control_vif.link_state === RESET_CODE) begin
          carries_packets = 0;
          is_message_corrupted_now.delete();
          good_requests.delete();
          unexpected_messages.forget();
        end
      end
      forever begin
        @(control_vif.training_step);
        unexpected_messages.note_step(control_vif.training_step);
      end
      forever begin
        // Pin may glitch between two clocks
        @(control_vif.cb);
        if (control_vif.cb.has_fatal_packet !== 1) continue;

        // `adapter_edges` processes the same edge first
        uvm_wait_for_nba_region();
        shown_at = $realtime;

        // Pin also reports events of the local Adapter, and
        // adapter_edge_watch counts one of those for each edge
        if (adapter_edges.explains_report()) continue;
        events.push_back($realtime);
        if (events.size() > ARRIVALS_KEPT) void'(events.pop_front());
        if (carries_packets) fork
          judge_reason("fatal_packet_has_reason", .is_for_parity_alone(0));
        join_none
      end
      forever begin
        do @(control_vif.cb); while (control_vif.cb.had_parity_error !== 0);
        do @(control_vif.cb); while (control_vif.cb.had_parity_error !== 1);
        if (carries_packets) fork
          judge_reason("parity_error_has_reason", .is_for_parity_alone(1));
        join_none
      end
    join
  endtask

  // Restarted remote sends its pattern to a design that still accepts
  // packets, which reads 64 UI of the pattern as a packet with an undefined
  // destination
  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionFromRemote) note_arrival(0, unexpected_messages.judge(t));
      return;
    end
    if (t.direction == SidebandDirectionToRemote) begin
      if (!carries_packets) is_header_left = 0;
      carries_packets = 1;
      unexpected_messages.note_local_start(t);
      if (is_message(t.opcode)) judge_answer(t);
      return;
    end
    note_arrival(!is_unreadable(t) && carries_data(t.opcode),
                 is_unreadable(t) || routes.is_misrouted(t) ||
                 !is_message(t.opcode) ? StrayMessageNone : unexpected_messages.judge(t));
    if (!is_unreadable(t)) begin
      if (routes.is_misrouted(t)) note_misrouted(t);
      else if (has_undefined_value(t) ||
               has_undefined_width(t, unexpected_messages.spoiler.is_x8)) note_undefined(t);
      else if (is_message(t.opcode)) good_requests[t.message]++;
      return;
    end
    corruption_time = $realtime;
    unreported_corruptions.push_back($realtime);
    if (control_vif.link_state === RESET_CODE ||
        !carries_packets && t.message != SidebandMsgTrainErrorEntryReq) begin
      messages_not_judged++;
      return;
    end
    if (is_message(t.opcode)) is_message_corrupted_now[t.message] = 1;
    fork
      judge_pin("corrupted_message_reported_on_rdi", t.convert2string(), t.start_time);
      judge_parity_bit(t.convert2string());
    join_none
  endfunction

  // These get no response. The first kind is reported as an unconsumed message,
  // and the second kind ends the training
  local function void note_undefined(sideband_packet t);
    is_message_corrupted_now[t.message] = 1;
    undefined_seen++;
    if (!has_undefined_value(t) || !carries_packets ||
        control_vif.link_state inside {RESET_CODE, TRAINERROR_CODE}) return;
    fork
      judge_undefined(t.convert2string(), t.start_time);
    join_none
  endfunction

  local task judge_undefined(string packet, realtime started_at);
    int unsigned count;
    int unsigned above_before = routes.invalid_routes_from_adapter;
    #(TIME_TO_SHOW);
    judging_log::note(get_name());
    undefined_judged++;
    count = events_since(started_at);
    if (count == 0 || count > 1 && routes.invalid_routes_from_adapter == above_before ||
        control_vif.has_unread_message !== 1)
      `uvm_error("undefined_value_shows", $sformatf(
          {"expected one report of an unconsumed message for %s, actual ",
           "%0d and the bit at 0b%b"}, packet, count,
          control_vif.has_unread_message))
  endtask

  local function void note_arrival(bit is_good_with_data, stray_message_e unexpected_message);
    arrivals.push_back('{$realtime, is_good_with_data, unexpected_message});
    if (arrivals.size() > ARRIVALS_KEPT) void'(arrivals.pop_front());
  endfunction

  local function void note_misrouted(sideband_packet t);
    unreported_misroutes.push_back($realtime);
    if (control_vif.link_state === RESET_CODE || !carries_packets) return;
    if (control_vif.link_state === TRAINERROR_CODE && ended_at < t.start_time)
    begin
      routes_after_end++;
      return;
    end
    fork
      judge_pin("invalid_route_is_fatal", t.convert2string(), t.start_time);
    join_none
  endfunction

  // Each packet is reported for one clock, also while the pin is still high for
  // an earlier one
  local task judge_pin(string rule_id, string packet, realtime started_at);
    realtime ended_at = $realtime;
    int unsigned count;
    #(TIME_TO_SHOW);
    judging_log::note(get_name());
    messages_judged++;
    if (ended_at - shown_at > LONGEST_PACKET)
      `uvm_error(rule_id, $sformatf(
          "expected a fatal packet for %s, actual none", packet))
    foreach (events[i])
      if (events[i] > started_at && events[i] <= ended_at + TIME_TO_SHOW)
        count++;

    // Packet of the local Adapter may be reported at the same time
    if (count > 1 && routes.invalid_routes_from_adapter == 0)
      `uvm_error("event_for_each_packet", $sformatf(
          "expected one clock of a fatal packet for %s, actual %0d", packet,
          count))
  endtask

  // Bit stays until the next reset, so any packet may have set it
  local task judge_parity_bit(string packet);
    #(TIME_TO_SHOW);
    if (control_vif.had_parity_error !== 1)
      `uvm_error("parity_error_logged", $sformatf(
          "expected the status bit for a wrong parity after %s, actual 0b%b",
          packet, control_vif.had_parity_error))
  endtask

  // Packet may still be in transmission when the pin rises
  local task judge_reason(string rule_id, bit is_for_parity_alone);
    realtime risen_at = $realtime;

    // State at the clock edge that sampled the pin, as the state may change
    // with it
    bit is_in_sbinit = control_vif.cb.link_state === SBINIT_CODE;
    bit has_cut;
    bit has_unread_message_queued;

    // Flags follow directly after the event, and a reset may clear them
    // between two clock edges
    repeat (2) @(control_vif.cb);
    has_cut = control_vif.cb.has_cut_packet === 1 || cut_flag_at >= risen_at;
    has_unread_message_queued = control_vif.cb.has_unread_message === 1 ||
                  unread_flag_time >= risen_at;
    #(LONGEST_PACKET);
    if (is_for_parity_alone ? corruption_time >= risen_at - TIME_TO_SHOW :
                              has_unreported_since(unreported_corruptions, risen_at)) begin
      corruption_seen += !is_for_parity_alone;
      return;
    end
    if (corrupted_above_at >= risen_at - TIME_TO_SHOW &&
        (is_for_parity_alone || unreported_routes_above > 0)) begin
      judging_log::note(get_name());
      if (is_for_parity_alone) return;
      unreported_routes_above--;
      corrupted_above_seen++;
      return;
    end
    if (!is_for_parity_alone && has_unreported_since(unreported_misroutes, risen_at)) begin
      judging_log::note(get_name());
      misrouted_seen++;
      return;
    end
    if (!is_for_parity_alone && routes.takes_error()) begin
      judging_log::note(get_name());
      from_above_seen++;
      return;
    end
    if (!is_for_parity_alone && has_cut &&
        (is_header_error_reported(risen_at) ||
         risen_at <= cut_at + TIME_TO_TELL_CUT)) begin
      judging_log::note(get_name());
      cuts_seen++;
      return;
    end
    if (!is_for_parity_alone && has_unread_message_queued) begin
      stray_message_e unexpected_message = take_unexpected_message(risen_at);
      if (unexpected_message != StrayMessageNone && unexpected_messages.takes_report(
          unexpected_message)) begin
        judging_log::note(get_name());
        unexpected_messages_seen[unexpected_message]++;
        return;
      end
    end
    if (is_for_parity_alone ? early.explains_bit(risen_at) :
                              early.takes_report(risen_at)) return;
    if (may_miss_messages && is_in_sbinit && is_of_data_message(risen_at))
      errors_excused++;
    else
      `uvm_error(rule_id, $sformatf(
          "expected nothing wrong with a packet at %0t, actual a report of one",
          risen_at))
  endtask

  // Older packets caused no event, because the design didn't recognize them as
  // packets
  local function bit has_unreported_since(ref realtime untold[$], input realtime risen_at);
    while (untold.size() > 0) begin
      realtime ended_at = untold.pop_front();
      if (ended_at >= risen_at - TIME_TO_SHOW) return 1;
    end
    return 0;
  endfunction

  local function bit is_header_error_reported(realtime risen_at);
    return risen_at >= word_after_header_at &&
           risen_at <= word_after_header_at + TIME_TO_SHOW;
  endfunction

  // Pin rises directly after the last bit of a message with an undefined
  // destination
  local function stray_message_e take_unexpected_message(realtime risen_at);
    stray_message_e found = StrayMessageNone;
    foreach (arrivals[i])
      if (arrivals[i].ended_at inside {[risen_at - TIME_TO_SHOW : risen_at]})
      begin
        found = arrivals[i].unexpected_message;
        if (found inside {StrayMessageUnexpectedInSbInit, StrayMessageExitWithoutError})
          arrivals[i].unexpected_message = StrayMessageNone;
      end
    return found;
  endfunction

  // Pin rose during the first packet that ends after the rise
  local function bit is_of_data_message(realtime risen_at);
    foreach (arrivals[i])
      if (arrivals[i].ended_at > risen_at - TIME_TO_SHOW)
        return arrivals[i].is_good_with_data;
    return 0;
  endfunction

  local function void judge_answer(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    foreach (is_message_corrupted_now[request])
      if (messages.is_request(request) && messages.answers(t.message, request))
      begin
        if (good_requests[request] > 0) begin
          good_requests[request]--;
          continue;
        end
        `uvm_error("corrupted_message_gets_no_resp", $sformatf(
            "expected no response to an undefined %s, actual %s",
            request.name(),
            t.convert2string()))
      end
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("corrupted_messages", $sformatf(
        {"%0d checked, %0d arrived while the design searches for patterns, ",
         "%0d errors excused for a message with data in SBINIT, ",
         "%0d without a route in TRAINERROR"},
        messages_judged, messages_not_judged, errors_excused,
        routes_after_end), UVM_LOW)
    `uvm_info("fatal_reasons", $sformatf(
        {"%0d broken, %0d without a route, %0d of the local Adapter, ",
         "%0d truncated, unconsumed %p, %0d of the local Adapter broken"},
        corruption_seen, misrouted_seen, from_above_seen, cuts_seen, unexpected_messages_seen,
        corrupted_above_seen), UVM_LOW)
    `uvm_info("undefined_values_summary", $sformatf(
        "%0d such messages, %0d checked by their report", undefined_seen,
        undefined_judged), UVM_LOW)
    `uvm_info("lost_packets", $sformatf(
        {"%0d words truncated and %0d headers without data reported once, ",
         "%0d partial patterns not reported"},
        words_reported, header_errors_reported, patterns_cut), UVM_LOW)
  endfunction
endclass
