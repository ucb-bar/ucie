// Forwards the design's own packets, the start pattern, and those packets of
// the remote that the design may rely on. These are a response while the
// design's request for it is pending, and a request of the state that the
// remote is in. The checkers that a message enables or disables subscribe here.
// Checkers of broken or out-of-order messages subscribe to the monitor
class heard_message_filter extends uvm_subscriber #(sideband_packet);
  uvm_analysis_port #(sideband_packet) message_received_port;

  // Messages of the remote for the design's PHY that no rule requires the
  // design to process
  uvm_analysis_port #(sideband_packet) unheard_port;

  remote_link_status status;
  message_spoiler spoiler;
  remote_message_port messages;

  // Total time in which the filter ignored messages of the remote
  local realtime time_off;

  // Remote has to finish a recalibration that it started, also when it
  // leaves ACTIVE before the end
  local bit is_recalibrating;

  // Remote's previous state, because the remote may be leaving a state
  // while a request of that state is still in transmission
  local training_state_e last_state = StateReset;
  local realtime changed_at;

  // Invalid message that the remote sent before it entered ACTIVE, and that
  // was still in transmission at that time
  local sideband_msg_e cut_kind = SidebandMsgUndefined;
  local sideband_packet cut_packet;
  local sideband_packet last_undefined_message;

  // Time of the last note without message bits whose message has arrived
  local realtime last_note_received = -1;
  local realtime cut_noted_at;
  local int unsigned cut_seen;

  local int unsigned open_requests[sideband_msg_e];
  local int unsigned left_out[string];

  `uvm_component_utils(heard_message_filter)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    message_received_port = new("message_received_port", this);
    unheard_port = new("unheard_port", this);
  endfunction

  // In ACTIVE all earlier faults are cleared
  virtual task run_phase(uvm_phase phase);
    training_state_e state = status.state;
    forever begin
      wait (status.state != state);
      last_state = state;
      changed_at = $realtime;
      state = status.state;
      if (state != StateActive || !spoiler.has_sent_undefined_message) continue;
      time_off += $realtime - spoiler.undefined_message_start;
      spoiler.has_sent_undefined_message = 0;
      cut_packet = spoiler.undefined_packet;
      cut_noted_at = spoiler.undefined_message_time;
      cut_kind = (cut_packet != null ? cut_packet == last_undefined_message
                                     : cut_noted_at == last_note_received) ?
                     SidebandMsgUndefined : spoiler.undefined_kind;
    end
  endtask

  virtual function void write(sideband_packet t);
    string reason;
    bit is_expected;
    if (t.direction == SidebandDirectionFromRemote && !t.is_clock_pattern &&
        spoiler.has_sent_undefined_message && spoiler.undefined_packet != null &&
        has_bits_of(t, spoiler.undefined_packet))
      last_undefined_message = spoiler.undefined_packet;
    if (t.direction == SidebandDirectionFromRemote && !t.is_clock_pattern &&
        spoiler.has_sent_undefined_message && spoiler.undefined_packet == null &&
        t.message == spoiler.undefined_kind && t.start_time >= spoiler.undefined_message_time)
      last_note_received = spoiler.undefined_message_time;
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionToRemote) open_requests.delete();
      is_recalibrating = 0;
    end else if (t.direction == SidebandDirectionToRemote) begin
      if (sideband_message_table::get().is_request(t.message))
        open_requests[t.message]++;
    end else reason = unreceived_reason(t, is_expected);
    if (reason == "") begin
      message_received_port.write(t);
      return;
    end
    left_out[reason]++;
    if (counts_for_design(t)) unheard_port.write(t);
    if (!is_expected && !spoiler.has_sent_undefined_message && !was_cut(t))
      `uvm_error("message_is_received", $sformatf(
          "expected a message for the local PHY from a remote without faults, %s %s",
          {"actual ", reason, ":"}, t.convert2string()))
  endfunction

  local static function bit has_bits_of(sideband_packet t,
                                        sideband_packet sent);
    return t.header_seen == sent.pack_header() &&
           t.data_seen == sent.pack_data();
  endfunction

  // Excludes one message for each note of the remote, and only with matching
  // bits. Where only the kind is known, the first one after the note is
  // excluded. The remote had issued it before ACTIVE then, and its first bit
  // may follow a gap later
  local function bit was_cut(sideband_packet t);
    if (cut_kind == SidebandMsgUndefined) return 0;
    if (cut_packet != null ? !has_bits_of(t, cut_packet) :
        t.message != cut_kind || t.start_time < cut_noted_at) return 0;
    cut_kind = SidebandMsgUndefined;
    cut_seen++;
    return 1;
  endfunction

  // Packets with another destination and register requests aren't messages to
  // the design's PHY
  local function string unreceived_reason(sideband_packet t, output bit is_expected);
    sideband_message_table messages = sideband_message_table::get();
    training_state_e state;
    is_expected = !is_unreadable(t) &&
                  (!is_message(t.opcode) || !route_checker::has_invalid_route(t) &&
                   t.destination[1:0] != 2'(SidebandLayerPhy));
    if (is_expected) return "for the Adapter or for registers";
    if (!counts_for_design(t)) return "undefined for the local PHY";
    if (messages.is_response(t.message))
      return takes_answer(t) ? "" : {"no request for ", t.message.name()};
    if (training_order_checker::find_state(t.message, state) &&
        !state_when_sent(state, t) || !fits_recalibration(t))
      return {t.message.name(), " in ", status.state.name()};
    return "";
  endfunction

  // Remote sends these requests in ACTIVE, and they may be on the wire only
  // in PHYRETRAIN. A TX adjust request counts while the flow is open.
  // adjustment_answer_checker checks the response
  local function bit fits_recalibration(sideband_packet t);
    case (t.message)
      SidebandMsgRecalTrackPatternInitReq: begin
        if (!state_when_sent(StateActive, t)) return 0;
        is_recalibrating = 1;
      end
      SidebandMsgRecalTrackTxAdjustReq: return is_recalibrating;
      SidebandMsgRecalTrackPatternDoneReq: begin
        if (!is_recalibrating) return 0;
        is_recalibrating = 0;
      end
      default: ;
    endcase
    return 1;
  endfunction

  // Request belongs to the state in which the remote issued it. The request
  // may wait behind other packets and appear on the wire only after the remote
  // has left that state
  local function bit state_when_sent(training_state_e state, sideband_packet t);
    return status.state == state ||
           last_state == state && t.start_time <= changed_at ||
           messages.state_when_sent(t.message, t.start_time, state);
  endfunction

  // Final response follows a Stall
  local function bit is_stall(sideband_packet t);
    return t.message == SidebandMsgRecalTrackTxAdjustResp ?
               t.message_info[1:0] == TxAdjustStatusStall : t.is_stall();
  endfunction

  local function bit takes_answer(sideband_packet t);
    foreach (open_requests[request])
      if (open_requests[request] > 0 &&
          sideband_message_table::get().answers(t.message, request)) begin
        if (!is_stall(t)) open_requests[request]--;
        return 1;
      end
    return 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (spoiler.has_sent_undefined_message) time_off += $realtime - spoiler.undefined_message_start;
    `uvm_info("received_messages_checked", $sformatf(
        "on for %0d of %0d ns", longint'(($realtime - time_off) / 1ns),
        longint'($realtime / 1ns)), UVM_LOW)
    if (cut_seen != 0)
      `uvm_info("undefined_req_into_active", $sformatf(
          "%0d odd messages from before ACTIVE came in it", cut_seen),
          UVM_LOW)
    foreach (left_out[reason])
      `uvm_info("message_not_received", $sformatf("%0d, %s", left_out[reason], reason),
                UVM_LOW)
  endfunction
endclass
