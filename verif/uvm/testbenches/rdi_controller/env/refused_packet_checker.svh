// Packet that the block refuses is lost, so only packets without a meaning
// for the block may be refused
class refused_packet_checker extends uvm_subscriber #(sideband_packet);
  // The one message that a test expects to be refused, if any
  sideband_msg_e expected_message = SidebandMsgUndefined;

  // Set by a test whose remote responds after the time limit of the block
  bit has_late_answers;

  // Set by a test whose remote sends Stall responses without a request
  bit has_unasked_stalls;

  // Set by a test whose remote requests Active again before it has a response.
  // The remote has our response only once its last bit has left the die. Until
  // then its next request breaks the rule of one open request, and the PHY may
  // accept or drop it. The response to the first request also answers the
  // second
  bit has_repeated_requests;
  local bit active_is_open;

  // Our responses as they leave the die, for a testbench that provides them.
  // Without them a response counts as received once the block has sent it
  uvm_analysis_imp_left #(sideband_packet, refused_packet_checker) left_imp;
  bit hears_of_leaving;

  // Our own open requests, and whether a LinkError has overtaken each of them
  // since. In that case "The Link is down", and once RDI is back in Reset the
  // block ignores the response. A new request of the same kind makes the
  // response count again. The response to a LinkError request has its own rule
  // below
  uvm_analysis_imp_event #(layer_event, refused_packet_checker) event_imp;
  local bit overtaken[sideband_msg_e];

  layer_link_status link;

  local int unsigned refusals;

  `uvm_component_utils(refused_packet_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    left_imp = new("left_imp", this);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void write(sideband_packet t);
    bit was_open = active_is_open;
    note_active(t);
    note_own_request(t);
    if (has_repeated_requests && was_open &&
        t.message == SidebandMsgLinkMgmtRdiReqActive && !t.is_stall()) begin
      if (t.was_refused) situation_log::note("repeated_active_dropped");
      else situation_log::note("repeated_active_taken");
      return;
    end
    if (!t.was_refused || t.has_undefined_info() ||
        has_unasked_stalls && t.is_stall() || was_overtaken(t)) return;
    refusals++;
    if (t.message == SidebandMsgLinkMgmtRdiRspLinkError) judge_late_answer(t);
    else if (has_late_answers && link.status == StatusLinkError &&
             sideband_message_table::get().is_link_management_response(
                 t.message)) return;
    else if (expected_message == SidebandMsgUndefined ||
             t.message != expected_message) report_refusal(t);
  endfunction

  virtual function void write_event(layer_event item);
    if (item.kind == LayerEventResetStarted) overtaken.delete();
    if (item.kind == LayerEventStatusChanged &&
        item.now.pl_state_sts == StatusLinkError)
      foreach (overtaken[request]) overtaken[request] = 1;
  endfunction

  local function void note_own_request(sideband_packet packet);
    if (packet.is_stall()) return;
    if (packet.direction == SidebandDirectionFromRemote) begin
      sideband_msg_e request = request_behind(packet);
      if (!packet.was_refused) overtaken.delete(request);
    end else if (packet.message != SidebandMsgLinkMgmtRdiReqLinkError &&
                 sideband_message_table::get().is_link_management_request(
                     packet.message)) overtaken[packet.message] = 0;
  endfunction

  local function sideband_msg_e request_behind(sideband_packet answer);
    foreach (overtaken[request])
      if (sideband_message_table::get().answers(answer.message, request))
        return request;
    return SidebandMsgUndefined;
  endfunction

  local function bit was_overtaken(sideband_packet answer);
    sideband_msg_e request = request_behind(answer);
    if (answer.is_stall() || link.status != StatusReset ||
        request == SidebandMsgUndefined || !overtaken[request]) return 0;
    overtaken.delete(request);
    situation_log::note("answer_to_overtaken_request_refused");
    return 1;
  endfunction

  local function void note_active(sideband_packet packet);
    if (packet.is_stall()) return;
    if (packet.message == SidebandMsgLinkMgmtRdiReqActive &&
        packet.direction == SidebandDirectionFromRemote && !packet.was_refused)
      active_is_open = 1;
    if (!hears_of_leaving) note_answer(packet);
  endfunction

  virtual function void write_left(sideband_packet packet);
    if (!packet.is_stall()) note_answer(packet);
  endfunction

  local function void note_answer(sideband_packet packet);
    if (packet.message == SidebandMsgLinkMgmtRdiRspActive &&
        packet.direction == SidebandDirectionToRemote) active_is_open = 0;
  endfunction

  // Software may end LinkError before the remote has responded. RDI may leave
  // it in this same clock, which its monitor has already reported
  local function void judge_late_answer(sideband_packet answer);
    if (link.status == StatusLinkError) report_refusal(answer);
  endfunction

  local function void report_refusal(sideband_packet packet);
    `uvm_error("packet_refused", $sformatf(
        "expected the block to take %s in %s, actual refused",
        packet.convert2string(), layer_types_pkg::status_name(link.status)))
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (expected_message != SidebandMsgUndefined && refusals != 1)
      `uvm_error("packet_refused", $sformatf(
          "expected %s refused once, actual %0d times",
          expected_message.name(), refusals))
  endfunction
endclass
