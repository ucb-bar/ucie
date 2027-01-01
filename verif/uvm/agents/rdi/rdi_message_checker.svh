typedef enum int {
  RdiMessageActiveAfterHandshake,
  RdiMessageActiveOnceAgreed,
  RdiMessageActiveRequestHasCause,
  RdiMessageActiveRequestOnNewLink,
  RdiMessageActiveResponseHasRequest,
  RdiMessagePmMessageAfterStall,
  RdiMessagePmnakAfterMessage,
  RdiMessagePmRequestRefused,
  RdiMessagePmRefusalNotEarly,
  RdiMessagePmRefusalInTime,
  RdiMessagePmRetryNotEarly,
  RdiMessageStateChangeAnnounced,
  RdiMessageLinkErrorAnnounced,
  RdiMessageLinkErrorEndsAnswers
} rdi_message_rule_e;

// Checks that the PHY's RDI state matches its sideband messages. Needs the RDI
// events and the sideband packets of the same PHY.
class rdi_message_checker extends
    protocol_rule_checker #(rdi_message_rule_e);
  uvm_analysis_imp #(layer_event, rdi_message_checker) event_imp;
  uvm_analysis_imp_message #(sideband_packet, rdi_message_checker) message_imp;

  // Same packets at the time they leave the die, if that is later. With
  // this bit set, a local message only counts as sent once it has left.
  uvm_analysis_imp_left #(sideband_packet, rdi_message_checker) left_imp;
  bit hears_of_leaving;
  local bit response_is_leaving;

  // With this bit set, the time after a refusal starts with the last bit of the
  // refusal. Only for a testbench whose sideband wires run at the rate of the
  // spec.
  bit times_leaving_refusal;
  local bit refusal_is_leaving;
  local realtime refusal_exit_time;

  `uvm_component_utils(rdi_message_checker)

  // How long the link has to stay in Active before the PHY refuses a PM
  // request, and the time limit for that answer. The environment has to set
  // both.
  realtime pm_watch_time;
  realtime pm_answer_limit;

  // Minimum time between a refusal and the next request for Active
  realtime pm_retry_time;
  local sleep_retry_timer refusal_retry_timer;
  realtime clock_period;

  // Time limit from the last response to Active on RDI, including a clock
  // handshake with the Adapter
  realtime active_limit;

  // Set if the sideband stays up during LinkError. The remote then has to be
  // informed of LinkError before RDI leaves that state.
  bit checks_linkerror_request;

  // Time a message may take from the PHY's decision to this checker if the
  // sideband is a serial wire. With 0 the rule applies from the first clock.
  realtime message_time;
  local realtime linkerror_time;

  // One die has informed the other of LinkError, or no message is needed
  local bit linkerror_known;

  // Active handshake since the link was last in Active. A response from
  // before the local request belongs to the previous link.
  local bit request_sent;
  local bit response_sent;
  local bit response_received;

  // Events of the current time step. Two monitors report the same clock in an
  // undefined order.
  local layer_event pending_events[$];
  local sideband_packet pending_messages[$];
  local sideband_packet left[$];

  local logic [3:0] status;
  local logic [3:0] request;
  local bit nop_seen;
  local bit active_asked;
  local bit is_stalled;
  local bit pmnak_received;

  local bit local_pm_request_pending;

  // pl_inband_pres has not been low since the last time RDI was up
  local bit presence_held_since_link_up;

  // PM request from the remote without a response, and whether the link was
  // disturbed since it arrived
  local bit remote_pm_request_pending;
  local bit pm_was_disturbed;
  local realtime pm_request_time;

  // Last time each message was sent by either die, since both agreed on
  // Active. The remote may request an exit before RDI shows Active.
  local realtime last_message_time[sideband_msg_e];
  local realtime active_agreed_time;

  // Exit requests without a response, by direction. A request from before the
  // agreement on Active stays pending after it.
  local bit [1:0] exit_request_pending[sideband_msg_e];
  local bit active_status_pending;

  // Reset and Retrain may change directly to LinkReset or Disabled if one of
  // the two dies has requested that state from the other
  local bit exit_requested;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    refusal_retry_timer = sleep_retry_timer::type_id::create("refusal_retry_timer");
    event_imp = new("event_imp", this);
    message_imp = new("message_imp", this);
    left_imp = new("left_imp", this);
  endfunction

  virtual function string rule_name(rdi_message_rule_e rule);
    return rule.name();
  endfunction

  virtual function void write(layer_event item);
    pending_events.push_back(item);
  endfunction

  virtual function void write_message(sideband_packet packet);
    pending_messages.push_back(packet);
  endfunction

  virtual function void write_left(sideband_packet packet);
    if (packet.direction == SidebandDirectionToRemote) left.push_back(packet);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      watch_agreement();
    join_none
    forever begin
      wait (pending_events.size() != 0 || pending_messages.size() != 0 || left.size() != 0);
      uvm_wait_for_nba_region();
      check_step();
    end
  endtask

  // RDI may stay in one state forever, so a change of state can't be the
  // trigger for this check
  local task watch_agreement();
    forever begin
      realtime since;
      wait (active_status_pending && active_limit != 0);
      since = active_agreed_time;
      #(since + active_limit + clock_period - $realtime);
      if (active_status_pending && active_agreed_time == since) settle_agreement();
      wait (!active_status_pending || active_agreed_time != since);
    end
  endtask

  virtual function void extract_phase(uvm_phase phase);
    super.extract_phase(phase);
    check_step();
    settle_agreement();
    if (refusal_is_leaving &&
        $realtime - refusal_exit_time > pm_answer_limit + clock_period)
      check_leaving_refusal();
  endfunction

  // Request may be answered within its own clock, so events are processed
  // before messages, and a new state last
  local function void check_step();
    foreach (pending_events[i]) note_event(pending_events[i]);
    foreach (pending_messages[i]) check_message(pending_messages[i]);
    foreach (left[i]) note_left(left[i]);
    foreach (pending_events[i])
      if (pending_events[i].kind == LayerEventStatusChanged) check_state(pending_events[i]);
    pending_events.delete();
    pending_messages.delete();
    left.delete();
  endfunction

  local function void check_leaving_refusal();
    `AGENT_CHECK_RULE(RdiMessagePmRefusalInTime,
                $realtime - refusal_exit_time <= pm_answer_limit + clock_period,
                ("expected the last bit of the answer within %0t, actual %0t",
                 pm_answer_limit, $realtime - refusal_exit_time))
    `uvm_info("refusal", $sformatf("left after %0t in %s",
                                   $realtime - refusal_exit_time,
                                   status_name(status)), UVM_MEDIUM)
    refusal_is_leaving = 0;
  endfunction

  local function void note_left(sideband_packet packet);
    if (packet.message == SidebandMsgLinkMgmtRdiRspPmnak && refusal_is_leaving)
      check_leaving_refusal();
    if (packet.message != SidebandMsgLinkMgmtRdiRspActive || packet.is_stall() ||
        !response_is_leaving) return;
    response_is_leaving = 0;
    note_response_sent();
  endfunction

  // Remote may repeat its request. Only the first response of each die
  // counts.
  local function void note_response_sent();
    if (response_sent) return;
    response_sent = 1;
    note_agreement();
  endfunction

  local function void note_event(layer_event item);
    status = item.now.pl_state_sts;
    request = item.now.lp_state_req;
    if (item.kind == LayerEventStatusChanged && status == StatusLinkError)
      linkerror_time = $realtime;
    if (!item.now.pl_inband_pres) presence_held_since_link_up = 0;
    else if (status != StatusReset && is_link_down(status))
      presence_held_since_link_up = 1;
    case (item.kind)
      LayerEventResetEnded:        restart();
      LayerEventPresenceChanged:   active_status_pending = 0;
      LayerEventRequestChanged:    note_request();
      LayerEventStallAcknowledged: is_stalled = 1;
      default:                     ;
    endcase
  endfunction

  local function void restart();
    request_sent = 0;
    response_sent = 0;
    response_is_leaving = 0;
    response_received = 0;
    is_stalled = 0;
    pmnak_received = 0;
    presence_held_since_link_up = 0;
    active_status_pending = 0;
    remote_pm_request_pending = 0;
    refusal_is_leaving = 0;
    local_pm_request_pending = 0;
    refusal_retry_timer.forget();
    exit_requested = 0;
    linkerror_known = 0;
    last_message_time.delete();
    exit_request_pending.delete();
    start_state();
  endfunction

  // Reset and Retrain only end after a request for NOP followed by one for
  // Active
  local function void start_state();
    nop_seen = 0;
    active_asked = 0;
    note_request();
  endfunction

  local function void note_request();
    pm_was_disturbed |= request != RequestActive;
    if (request == RequestNop) nop_seen = 1;
    if (request == RequestActive && nop_seen) active_asked = 1;
  endfunction

  local function void check_state(layer_event item);
    logic [3:0] from = item.past.pl_state_sts;
    settle_agreement();
    note_linkerror(from);
    case (status)
      StatusActive:
        if (from != StatusActivePmnak) begin
          `AGENT_CHECK_RULE(RdiMessageActiveAfterHandshake,
                      response_sent && response_received,
                      ("expected Rsp.Active sent 0b1 and received 0b1, actual 0b%0b and 0b%0b",
                       response_sent, response_received))
          forget_announcements();
          presence_held_since_link_up = 1;
        end
      StatusActivePmnak:
        `AGENT_CHECK_RULE(RdiMessagePmnakAfterMessage, pmnak_received,
                    ("expected Rsp.PMNAK from the remote, actual none"))
      StatusRetrain:   check_announced(from, SidebandMsgLinkMgmtRdiReqRetrain);
      StatusLinkReset: check_announced(from, SidebandMsgLinkMgmtRdiReqLinkReset);
      StatusDisabled:  check_announced(from, SidebandMsgLinkMgmtRdiReqDisable);
      default:         ;
    endcase
    pmnak_received = 0;
    is_stalled = 0;
    exit_requested = 0;
    pm_was_disturbed = 1;
    if (is_link_down(status)) begin
      settle_pm_request();
      local_pm_request_pending = 0;
      refusal_retry_timer.forget();
      exit_request_pending.delete();
    end
    if (is_active(status)) return;
    request_sent = 0;
    response_sent = 0;
    response_is_leaving = 0;
    response_received = 0;
    start_state();
  endfunction

  // "Physical Layer must initiate the corresponding sideband handshake to
  // transition remote Link partner to the required state". If the link was
  // already down, there may be no sideband to do this.
  local function void note_linkerror(logic [3:0] from);
    if (status == StatusLinkError) linkerror_known |= is_link_down(from);
    if (from != StatusLinkError) return;
    if (checks_linkerror_request)
      `AGENT_CHECK_RULE(RdiMessageLinkErrorAnnounced, linkerror_known,
                  ("expected Req.LinkError of either die, actual none"))
    linkerror_known = 0;
  endfunction

  local function void forget_announcements();
    sideband_msg_e old[$];
    foreach (last_message_time[message])
      if (last_message_time[message] < active_agreed_time && !exit_request_pending.exists(message))
        old.push_back(message);
    foreach (old[i]) last_message_time.delete(old[i]);
  endfunction

  local function void close_exit(sideband_msg_e message, bit was_from_local_die);
    if (!exit_request_pending.exists(message)) return;
    exit_request_pending[message][was_from_local_die] = 0;
    if (exit_request_pending[message] == 0) exit_request_pending.delete(message);
  endfunction

  // PM request that arrives after the link has failed gets no response. The
  // same holds for one that crosses a LinkError request.
  local function void note_pm_request();
    if (is_link_down(status) || linkerror_known) return;
    remote_pm_request_pending = 1;
    pm_was_disturbed = status != StatusActive || request != RequestActive;
    pm_request_time = $realtime;
  endfunction

  // This time limit applies in every state, unlike the limit between the
  // Adapters. It ends with the link.
  local function void settle_pm_request();
    if (remote_pm_request_pending && pm_answer_limit != 0)
      `AGENT_CHECK_RULE(RdiMessagePmRefusalInTime,
                  $realtime - pm_request_time <= pm_answer_limit + clock_period,
                  ("expected an answer within %0t of a PM request, actual %0t",
                   pm_answer_limit, $realtime - pm_request_time))
    remote_pm_request_pending = 0;
  endfunction

  // "If pl_state_sts = Active and lp_state_req = Active and it remains this way
  // for 1us after receiving the PM Request"
  local function void check_pm_answer(sideband_packet packet);
    `AGENT_CHECK_RULE(RdiMessagePmRequestRefused, packet.message == SidebandMsgLinkMgmtRdiRspPmnak,
                ("expected Rsp.PMNAK because this side requests no power management, actual %s",
                 packet.convert2string()))
    if (remote_pm_request_pending && !pm_was_disturbed)
      `AGENT_CHECK_RULE(RdiMessagePmRefusalNotEarly,
                  $realtime - pm_request_time + clock_period >= pm_watch_time,
                  ("expected at least %0t in Active before it, actual %0t",
                   pm_watch_time, $realtime - pm_request_time))
    if (remote_pm_request_pending && times_leaving_refusal) begin
      refusal_is_leaving = 1;
      refusal_exit_time = pm_request_time;
    end
    settle_pm_request();
  endfunction

  local function void check_own_pm_request(sideband_packet packet);
    `AGENT_CHECK_RULE(RdiMessagePmMessageAfterStall,
                is_stalled && requests_power_management(request),
                ("expected a stall with a PM request, actual 0b%0b with %s",
                 is_stalled, request_name(request)))
    if (refusal_retry_timer.is_retry(packet.message))
      `AGENT_CHECK_RULE(RdiMessagePmRetryNotEarly,
                  refusal_retry_timer.waited($realtime) + clock_period >= pm_retry_time,
                  ("expected at least %0t from Rsp.PMNAK to %s, actual %0t",
                   pm_retry_time, packet.convert2string(),
                   refusal_retry_timer.waited($realtime)))
    refusal_retry_timer.note_own_request();
    local_pm_request_pending = 1;
  endfunction

  // No message is needed if the link was already down
  local function void check_announced(logic [3:0] from,
                                      sideband_msg_e message);
    if (is_link_down(from)) return;
    `AGENT_CHECK_RULE(RdiMessageStateChangeAnnounced, last_message_time.exists(message),
                ("expected %s before %s, actual none", message.name(),
                 status_name(status)))
  endfunction

  // "Once Physical Layer has completed Link training, it must [...] reflect
  // pl_inband_pres=1". The request for Active may only follow after that.
  local function void check_active_request();
    `AGENT_CHECK_RULE(RdiMessageActiveRequestHasCause, active_asked,
                ("expected RequestActive before Req.Active, actual %s",
                 request_name(request)))
    if (status == StatusReset)
      `AGENT_CHECK_RULE(RdiMessageActiveRequestOnNewLink, !presence_held_since_link_up,
                  ("expected a fall of pl_inband_pres since the last link, %s",
                   "actual none"))
  endfunction

  local function void note_agreement();
    if (!response_sent || !response_received) return;
    active_agreed_time = $realtime;
    active_status_pending = status inside {StatusReset, StatusRetrain} &&
                  !exit_requested;
  endfunction

  // "Once the Physical Layer has sent and received the
  // {LinkMgmt.RDI.Rsp.Active} sideband message, it must transition pl_state_sts
  // to Active"
  local function void settle_agreement();
    if (active_status_pending && active_limit != 0)
      `AGENT_CHECK_RULE(RdiMessageActiveOnceAgreed, $realtime - active_agreed_time <= active_limit,
                  ("expected Active within %0t of the last answer, actual %0t",
                   active_limit, $realtime - active_agreed_time))
    active_status_pending = 0;
  endfunction

  // LinkError ends all other handshakes, so a pending request gets no response.
  // A Stall counts as a response.
  local function void check_answer(sideband_packet packet);
    if (!(packet.message inside {
            SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspL1,
            SidebandMsgLinkMgmtRdiRspL2,
            SidebandMsgLinkMgmtRdiRspPmnak, SidebandMsgLinkMgmtRdiRspRetrain,
            SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspDisable,
            SidebandMsgLinkMgmtRdiRspLinkError}) ||
        $realtime - linkerror_time < message_time) return;
    `AGENT_CHECK_RULE(RdiMessageLinkErrorEndsAnswers,
                packet.message == SidebandMsgLinkMgmtRdiRspLinkError,
                ("expected no answer but Rsp.LinkError in LinkError, actual %s",
                 packet.convert2string()))
  endfunction

  local function void check_message(sideband_packet packet);
    bit is_from_local_die = packet.direction == SidebandDirectionToRemote;
    if (is_from_local_die && status == StatusLinkError) check_answer(packet);

    // Stall only extends the time limit, and the response is still pending. A
    // message with an undefined MsgInfo has no meaning.
    if (packet.is_stall() || packet.has_undefined_info()) return;
    last_message_time[packet.message] = $realtime;
    case (packet.message)
      SidebandMsgLinkMgmtRdiReqActive:
        if (is_from_local_die) begin
          check_active_request();
          request_sent = 1;
        end
      SidebandMsgLinkMgmtRdiRspActive:
        if (is_from_local_die) begin
          `AGENT_CHECK_RULE(RdiMessageActiveResponseHasRequest, active_asked,
                      ("expected RequestActive before Rsp.Active, actual %s",
                       request_name(request)))
          if (hears_of_leaving) response_is_leaving = 1;
          else note_response_sent();
        end else if (request_sent && !response_received) begin
          response_received = 1;
          note_agreement();
        end
      SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2:
        if (is_from_local_die) check_own_pm_request(packet);
        else begin
          refusal_retry_timer.note_request_of_remote(packet.message);
          note_pm_request();
        end
      SidebandMsgLinkMgmtRdiRspPmnak, SidebandMsgLinkMgmtRdiRspL1, SidebandMsgLinkMgmtRdiRspL2:
        if (is_from_local_die) check_pm_answer(packet);
        else if (packet.message == SidebandMsgLinkMgmtRdiRspPmnak && local_pm_request_pending)
        begin
          local_pm_request_pending = 0;
          pmnak_received = 1;
          refusal_retry_timer.note_refusal();
        end
      SidebandMsgLinkMgmtRdiReqLinkError: begin
        settle_pm_request();
        linkerror_known = 1;
      end
      SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable: begin
        exit_requested = 1;
        active_status_pending = 0;
        exit_request_pending[packet.message][is_from_local_die] = 1;
      end
      SidebandMsgLinkMgmtRdiRspLinkReset:
        close_exit(SidebandMsgLinkMgmtRdiReqLinkReset, !is_from_local_die);
      SidebandMsgLinkMgmtRdiRspDisable:
        close_exit(SidebandMsgLinkMgmtRdiReqDisable, !is_from_local_die);
      default: ;
    endcase
  endfunction
endclass
