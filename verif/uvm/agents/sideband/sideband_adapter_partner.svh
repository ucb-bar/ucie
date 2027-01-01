// Models the state machine of one Adapter as far as its sideband messages show
// it. Usually this is the remote's Adapter. A model of the design may use the
// class for the local side.
class sideband_adapter_partner extends sideband_state_partner;
  // Exit that both dies agreed on. If two requests cross, the higher value
  // has priority.
  typedef enum int {ExitNone, ExitToLinkReset, ExitToDisabled} exit_e;

  adapter_capabilities_s capabilities;

  // Sends different capabilities on each link in the fields that this die
  // doesn't use
  bit changes_unused_capabilities;

  // Messages that are never sent, for the timeouts of the other die
  bit withholds[sideband_msg_e];

  // Set by a test whose Protocol Layer also requests a PM state
  bit grants_sleep;

  // Whether the Protocol Layer above requests Active and accepts data
  local bit active_wanted = 1;
  local bit receiver_open = 1;

  local bit rdi_is_active;
  local bit is_advertised;
  local bit was_sent;
  local bit was_heard;
  local adapter_capabilities_s other_capabilities;
  local exit_e agreed_exit;

  // Exit that this side requested. After such a request there is no request
  // for Active.
  local exit_e requested_exit;

  // Spec doesn't require a new Active request if a Retrain interrupts the
  // first one before this side reached Active, so the old request may stay
  // valid. There is no second request before a response in either case.
  int unsigned new_request_percent = 50;

  // With this bit set, a response stays valid until this side has reached
  // Active, as in the design. Otherwise only a response after the Retrain
  // counts.
  bit keeps_sent_answer;

  // Active request without a response. The request is valid for this entry
  // to Active unless a new one has to follow.
  local bit active_request_pending;
  local bit active_request_valid;

  // Active request from the other side without a response
  local bit remote_request_pending;

  // Start of the last Retrain, and whether the response was sent before it
  local realtime retrain_start_time;
  local bit response_sent_before_retrain;

  // How often an Active request stayed valid through a Retrain, and how often
  // an old response arrived after the next entry to Active had begun
  int unsigned requests_kept;
  int unsigned old_answers;

  // Minimum time for which the PHY stays in Active after an agreed exit
  int unsigned exit_hold_clocks = 0;

  // PHY leaves the exit to this side and only exits by itself after this
  // many clocks. 0 is for a PHY that doesn't wait.
  int unsigned exit_wait_clocks = 0;

  `uvm_object_utils(sideband_adapter_partner)

  function new(string name = "");
    super.new(name);
    active_request = SidebandMsgLinkMgmtAdapter0ReqActive;
    active_response = SidebandMsgLinkMgmtAdapter0RspActive;
    capabilities = raw_streaming_capabilities();
  endfunction

  // The environment reports the RDI state. The parameter exchange starts with
  // the first entry to Active and isn't repeated after a Retrain.
  function void enter_rdi_active();
    rdi_is_active = 1;
    if (!is_advertised) advertise();
    continue_bring_up();
  endfunction

  // Each request still gets exactly one response. After both responses this
  // side was in Active, so a Retrain needs new ones.
  function void leave_rdi_active();
    bit keeps_request = !is_in_active() && $urandom_range(99) >=
                                           new_request_percent &&
                        (active_request_pending ||
                         response_received && !response_sent);
    bit previous_response_sent = response_received;
    bit keeps_answer = keeps_sent_answer && !is_in_active() && response_sent;
    rdi_is_active = 0;
    retrain_start_time = $realtime;
    response_sent_before_retrain = response_sent;
    link_lost();
    request_is_open = remote_request_pending;
    response_sent = keeps_answer;
    active_request_valid = keeps_request;
    if (!keeps_request) return;
    active_request_planned = 1;
    active_request_sent = 1;
    response_received = previous_response_sent;
    requests_kept++;
  endfunction

  virtual function void restart();
    super.restart();
    rdi_is_active = 0;
    is_advertised = 0;
    was_sent = 0;
    was_heard = 0;
    agreed_exit = ExitNone;
    requested_exit = ExitNone;
    active_request_pending = 0;
    active_request_valid = 0;
    remote_request_pending = 0;
  endfunction

  function void advertise();
    is_advertised = 1;
    if (changes_unused_capabilities)
      capabilities = add_unused_capabilities(raw_streaming_capabilities());
    plan(SidebandMsgAdvCapAdapter, 0, capabilities);
  endfunction

  function bit has_advertised();
    return is_advertised;
  endfunction

  function bit has_asked_for_active();
    return active_request_sent;
  endfunction

  // Packet has been sent, so the capabilities are known to the remote
  function bit has_sent_capabilities();
    return was_sent;
  endfunction

  // Whether the other side has sent a request that is still valid
  function bit was_asked();
    return remote_request_pending || response_sent;
  endfunction

  // For a side in which a Retrain cancels received requests
  function void forget_question();
    remote_request_pending = 0;
    request_is_open = 0;
  endfunction

  // Sends a message that a test withheld. A message that is illegal during a
  // Retrain is sent after it.
  function void release_answer();
    withholds.delete(active_response);
    if (!remote_request_pending || !rdi_is_active) return;
    request_is_open = 0;
    response_planned = 1;
    plan(active_response);
  endfunction

  function void set_wanted(bit active_wanted);
    this.active_wanted = active_wanted;
    continue_bring_up();
  endfunction

  function void set_receiver(bit is_open);
    receiver_open = is_open;
    continue_bring_up();
  endfunction

  // Requests a common exit from the other die. Returns 0 without a request
  // before the end of the bring-up, or if an earlier request already goes as
  // far.
  function bit request_exit(exit_e target);
    if (!is_agreed() || target <= agreed_exit || target <= requested_exit) return 0;
    requested_exit = target;
    continue_bring_up();
    plan(target == ExitToDisabled ? SidebandMsgLinkMgmtAdapter0ReqDisable
                                    : SidebandMsgLinkMgmtAdapter0ReqLinkReset);
    return 1;
  endfunction

  function bit is_agreed();
    return was_sent && was_heard &&
           agree_on_raw_streaming(capabilities, other_capabilities);
  endfunction

  function bit has_failed();
    return was_sent && was_heard && !is_agreed();
  endfunction

  function exit_e get_exit();
    return agreed_exit;
  endfunction

  task wait_for_agreed_exit();
    wait (agreed_exit != ExitNone);
  endtask

  // Returns once the link has gone down and may be trained again
  task wait_for_new_link();
    wait (agreed_exit == ExitNone);
  endtask

  local function void continue_bring_up();
    wants_active = rdi_is_active && active_wanted && is_agreed() &&
                   agreed_exit == ExitNone && requested_exit == ExitNone;
    plan_active_entry();
  endfunction

  protected virtual function bit may_answer_active();
    return receiver_open;
  endfunction

  protected virtual function void plan(sideband_msg_e message,
                                       bit [15:0] message_info = 0,
                                       bit [63:0] data = 0);
    if (withholds.exists(message) && withholds[message]) return;
    super.plan(message, message_info, data);
  endfunction

  // Response may be sent just before this side samples the Retrain and then
  // arrive during it. Once RDI is back in Active both sides start over, and a
  // request that was held until then counts as the new one.
  virtual function bit is_stale(planned_message_s message);
    if (message.ended_exchanges != ended_exchanges) return 1;
    if (message.message == active_request &&
        (active_request_sent || response_received || requested_exit != ExitNone))
      return 1;

    // Retrain doesn't cancel an exit request
    if (message.message inside {SidebandMsgLinkMgmtAdapter0ReqLinkReset,
                                SidebandMsgLinkMgmtAdapter0ReqDisable}) return 0;
    if (message.generation == generation) return 0;
    if (message.generation + 1 < generation) return 1;
    return message.message == active_request ||
           message.message == active_response && rdi_is_active;
  endfunction

  virtual function void observe(sideband_packet packet);
    if (packet.is_stall()) return;
    if (packet.direction == SidebandDirectionToRemote) receive(packet);
    else note_sent(packet.message);
  endfunction

  virtual function void note_start(sideband_msg_e message);
    super.note_start(message);
    if (message == active_request) begin
      active_request_pending = 1;
      active_request_valid = 1;
    end
    if (message == active_response) begin
      remote_request_pending = 0;
      request_is_open = 0;
    end
  endfunction

  // Request that is sent as RDI enters Retrain may have to be repeated
  // afterwards. A request that waited in the driver until the end of the
  // Retrain counts as the new one.
  virtual function void note_departure(sideband_msg_e message);
    super.note_departure(message);
    if (message != active_request) return;
    if (rdi_is_active && active_request_pending) begin
      active_request_valid = 1;
      active_request_planned = 1;
    end
    active_request_sent = active_request_valid;
  endfunction

  // The other side may have reached Active if both responses were sent before
  // the Retrain. That side then needs a new request.
  local function void take_active_answer(sideband_packet packet);
    bit is_old = packet.start_time < retrain_start_time;
    if (!active_request_pending) return;
    active_request_pending = 0;
    if (active_request_valid && !(is_old && response_sent_before_retrain)) begin
      response_received = 1;
      return;
    end
    old_answers++;
    if (!active_request_valid) return;
    active_request_valid = 0;
    active_request_planned = 0;
    active_request_sent = 0;
    continue_bring_up();
  endfunction

  local function void note_sent(sideband_msg_e message);
    case (message)
      SidebandMsgAdvCapAdapter: begin
        was_sent = 1;
        continue_bring_up();
      end
      SidebandMsgLinkMgmtAdapter0RspActive:
        response_sent = rdi_is_active || keeps_sent_answer;
      SidebandMsgLinkMgmtAdapter0RspLinkReset: agree(ExitToLinkReset);
      SidebandMsgLinkMgmtAdapter0RspDisable:   agree(ExitToDisabled);
      default:                                 ;
    endcase
  endfunction

  local function void receive(sideband_packet packet);
    case (packet.message)
      SidebandMsgAdvCapAdapter: begin
        was_heard = 1;
        other_capabilities = packet.data;
        continue_bring_up();
      end
      SidebandMsgLinkMgmtAdapter0ReqActive: begin
        request_is_open = 1;
        remote_request_pending = 1;
        plan_active_entry();
      end
      SidebandMsgLinkMgmtAdapter0RspActive:
        take_active_answer(packet);
      SidebandMsgLinkMgmtAdapter0ReqL1:
        plan(grants_sleep ? SidebandMsgLinkMgmtAdapter0RspL1
                          : SidebandMsgLinkMgmtAdapter0RspPmnak);
      SidebandMsgLinkMgmtAdapter0ReqL2:
        plan(grants_sleep ? SidebandMsgLinkMgmtAdapter0RspL2
                          : SidebandMsgLinkMgmtAdapter0RspPmnak);
      SidebandMsgLinkMgmtAdapter0ReqLinkReset: plan(SidebandMsgLinkMgmtAdapter0RspLinkReset);
      SidebandMsgLinkMgmtAdapter0ReqDisable:   plan(SidebandMsgLinkMgmtAdapter0RspDisable);
      SidebandMsgLinkMgmtAdapter0RspLinkReset: agree(ExitToLinkReset);
      SidebandMsgLinkMgmtAdapter0RspDisable:   agree(ExitToDisabled);
      default:                                 ;
    endcase
  endfunction

  local function void agree(exit_e target);
    if (target > agreed_exit) agreed_exit = target;
    link_lost();
  endfunction
endclass
