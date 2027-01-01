// Valid message of the remote that isn't expected in SBINIT, which has its
// own handshake and no response to any other message. The design doesn't
// consume it, so the design may report it once, and the training continues.
// Such a request gets no response, except for a TX adjust request, because the
// spec doesn't restrict that one to a state. `adjustment_answer_checker` checks
// it. Vendor-defined messages aren't reported, and an RDI request has to be
// accepted in each state, which `taken_request_checker` checks
class undue_message_checker extends uvm_subscriber #(sideband_packet);
  localparam logic [3:0] SBINIT_CODE = 1;

  // Report of a packet is visible within this time, and no following packet
  // has ended yet
  localparam realtime TIME_TO_SHOW = 50ns;

  route_checker routes;
  local virtual control_if control_vif;

  // Design has sent its first message, so it also accepts messages
  local bit takes_messages;
  local realtime came_at[$];
  local bit is_unanswered[sideband_msg_e];
  int unsigned messages_seen;

  // Used only by injected faults
  static bit has_message_not_due;
  static sideband_msg_e request_not_due = SidebandMsgUndefined;

  `uvm_component_utils(undue_message_checker)

  covergroup undue with function sample(bit is_request);
    option.per_instance = 1;
    option.comment = "a good message in SBINIT that isn't due there";
    asks: coverpoint is_request;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    undue = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(control_vif.link_state iff control_vif.link_state === SBINIT_CODE);
      takes_messages = 0;
      came_at.delete();
      has_message_not_due = 0;
      is_unanswered.delete();
    end
  endtask

  static function bit is_not_due(sideband_packet t);
    return is_message(t.opcode) && !t.is_clock_pattern &&
           !(t.message inside {
               SidebandMsgSbInitOutOfReset, SidebandMsgSbInitDoneReq, SidebandMsgSbInitDoneResp,
               SidebandMsgTrainErrorEntryReq, SidebandMsgTrainErrorEntryResp,
               SidebandMsgVendorDefined, SidebandMsgVendorDefinedWithData,
               SidebandMsgUndefined}) &&
           !sideband_message_table::get().is_link_management_request(t.message);
  endfunction

  virtual function void write(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionToRemote) begin
      takes_messages = 1;
      foreach (is_unanswered[request])
        if (messages.answers(t.message, request))
          `uvm_error("unexpected_req_gets_no_resp", $sformatf(
              "expected no response to %s from SBINIT, actual %s",
              request.name(), t.convert2string()))
      return;
    end

    // Repeated message is a new one, which may be expected at this time
    if (is_message(t.opcode)) is_unanswered.delete(t.message);
    if (control_vif.link_state !== SBINIT_CODE || !takes_messages ||
        is_unreadable(t) || routes.is_misrouted(t) || !is_not_due(t)) return;
    judging_log::note(get_name());
    messages_seen++;
    has_message_not_due = 1;
    came_at.push_back($realtime);
    undue.sample(messages.is_request(t.message));
    if (!messages.is_request(t.message) ||
        t.message == SidebandMsgRecalTrackTxAdjustReq) return;
    is_unanswered[t.message] = 1;
    request_not_due = t.message;
  endfunction

  // 1 if a report that rose at that time belongs to one of these messages. Such
  // a message has no other effect
  function bit explains(realtime risen_at);
    foreach (came_at[i])
      if (risen_at inside {[came_at[i] : came_at[i] + TIME_TO_SHOW]}) return 1;
    return 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("unexpected_messages", $sformatf("%0d in SBINIT", messages_seen),
              UVM_LOW)
  endfunction
endclass
