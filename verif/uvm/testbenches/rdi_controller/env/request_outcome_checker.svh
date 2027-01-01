typedef enum int {
  RequestOutcomeLinkErrorOvertakesRequest,
  RequestOutcomeRemoteLinkErrorFollowed,
  RequestOutcomeLinkErrorRequestAnswered,
  RequestOutcomeExitRequestedInPlaceOfActive,
  RequestOutcomeExitTakenInPlaceOfActive,
  RequestOutcomePmnakFollowsRefusal,
  RequestOutcomeSleepRefusedOnce,
  RequestOutcomeRemoteExitFollowed,
  RequestOutcomeOwnRequestAfterOneRefusal,
  RequestOutcomeNothingNewBeforeRefusal,
  RequestOutcomeOwnRequestOfferedSoon,
  RequestOutcomeExitAfterHandshake
} request_outcome_rule_e;

// Checks the outcome of a request that another event overtakes. "The priority
// order from highest to lowest is LinkError, Disabled, LinkReset", and the
// Adapter may leave a Retrain for one of the last two while Active is still
// requested
class request_outcome_checker extends
    protocol_rule_checker #(request_outcome_rule_e);
  uvm_analysis_imp_event #(layer_event, request_outcome_checker) event_imp;
  uvm_analysis_imp_message #(sideband_packet, request_outcome_checker)
      message_imp;
  uvm_analysis_imp_left #(sideband_packet, request_outcome_checker) left_imp;
  virtual phy_control_if phy_control_vif;
  virtual sideband_parallel_if given_vif;
  realtime clock_period = 1ns;

  // Spec gives no time limit for these, so both are limits of the
  // testbench. The first covers actions of the block alone, the second also
  // covers the training or a stall of the Adapter
  localparam int unsigned OWN_CLOCKS = 200;
  localparam int unsigned SHARED_CLOCKS = 12000;

  // Request that nothing blocks only has to pass the flops of the block
  localparam int unsigned OFFER_CLOCKS = 4;

  // State decided before the failure may still appear after it
  localparam int unsigned CROSSING_CLOCKS = 4;

  `uvm_component_utils(request_outcome_checker)

  phy_moment_collector moments;

  protected logic [3:0] status;
  local logic [3:0] request;

  // Open requests of both dies
  local bit is_open[sideband_direction_e][sideband_msg_e];

  // Exits from Active and Retrain that the remote requested or that it
  // confirmed with a response to our request. A message that arrives with RDI
  // already in the state belongs to this entry and not to a later one. Only a
  // request may belong to the next entry, as the remote reaches Active first
  local bit is_agreed[sideband_msg_e];

  // Requests of the remote that have our response while RDI hasn't changed yet
  protected bit is_granted[sideband_msg_e];

  // Number of PM requests that the block has refused
  int unsigned refusals_sent;

  // Start time of each wait for an outcome, or -1
  localparam realtime NEVER = -1;
  local realtime failed_at = NEVER;
  local realtime answer_owed_at = NEVER;
  local realtime refused_at = NEVER;
  protected realtime replaced_at = NEVER;
  protected realtime granted_at = NEVER;

  // Remote's request for LinkError. "The entry is also triggered if the
  // remote Link partner requested LinkError" is mandatory from Active and
  // Retrain and only permitted from Reset
  protected realtime linkerror_owed_at = NEVER;
  local bit exit_came_first;
  local int unsigned clocks_unfollowed;

  // Remote's request for LinkReset or Disabled received with RDI in Reset,
  // or for Disabled with RDI in LinkReset
  local realtime exit_owed_at = NEVER;
  local state_status_e owed_exit;
  protected state_request_e exit_goal;
  protected bit exit_was_asked;

  // Adapter's request after the acknowledged stall, whether the block may
  // send it to the remote, and the number of PM refusals that have left the die
  // since then
  local bit own_is_waiting;
  local bit own_is_due;
  local int unsigned refusals_before;

  // Number of clocks in which the block could have offered the request and has
  // not
  local int unsigned clocks_unoffered;
  local bit is_delay_judged;

  // Remote sent a PM request after the acknowledge
  local bit asked_in_wait;

  // Exit of RDI from Active is determined in both dies, and the change
  // takes a few clocks. A request that the Adapter makes in that time is too
  // late
  local bit way_out_is_settled;

  // Start time of the remote's wait for a PM refusal, whether the sideband
  // accepts the refusal in this clock, and whether a message of the block waits
  // for it
  local realtime sleep_asked_at = NEVER;
  local bit refusal_is_given;
  local bit is_offering;

  // The remote requests the same state, so no request to it is needed
  local bit remote_wants_exit;

  covergroup overtaken with function sample(
      sideband_direction_e asking, sideband_msg_e message);
    option.per_instance = 1;
    option.comment = "a LinkError with a request still open";
    who: coverpoint asking;
    what: coverpoint message {
      bins requests[] = {
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2,
        SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
        SidebandMsgLinkMgmtRdiReqDisable};
    }
    both: cross who, what;
  endgroup

  covergroup replaced with function sample(state_request_e goal, bit was_sent);
    option.per_instance = 1;
    option.comment = "exit to a down state requested in a Retrain in place of Active";
    where_to: coverpoint goal {
      bins goals[] = {RequestLinkReset, RequestDisabled};
    }
    active_was_sent: coverpoint was_sent;
    both: cross where_to, active_was_sent;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
    message_imp = new("message_imp", this);
    left_imp = new("left_imp", this);
    overtaken = new();
    replaced = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_control_if)::get(this, "", "vif", phy_control_vif))
      `uvm_fatal("no_interface", "no phy_control_if named vif")
    if (!uvm_config_db #(virtual sideband_parallel_if)::get(
            this, "", "given_vif", given_vif))
      `uvm_fatal("no_interface", "no sideband_parallel_if named given_vif")
  endfunction

  virtual function string rule_name(request_outcome_rule_e rule);
    return rule.name();
  endfunction

  local function void forget();
    own_is_due = 0;
    own_is_waiting = 0;
    way_out_is_settled = 0;
    sleep_asked_at = NEVER;
    refusal_is_given = 0;
    is_offering = 0;
    is_open.delete();
    is_agreed.delete();
    is_granted.delete();
    failed_at = NEVER;
    linkerror_owed_at = NEVER;
    answer_owed_at = NEVER;
    refused_at = NEVER;
    exit_owed_at = NEVER;
    forget_exit();
  endfunction

  local function void forget_exit();
    replaced_at = NEVER;
    granted_at = NEVER;
    exit_was_asked = 0;
    remote_wants_exit = 0;
  endfunction

  local function bit is_over(realtime since, int unsigned clocks);
    return since != NEVER && $realtime - since > clocks * clock_period;
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(phy_control_vif.driver_cb);
      if (phy_control_vif.driver_cb.reset !== 0) begin
        forget();
        continue;
      end

      // Outcome that is already visible is checked where it appears
      moments.settle();
      check_time();
      check_linkerror();

      // Reset of the sideband removes the earlier requests of the remote
      if (phy_control_vif.sideband_is_down) sleep_asked_at = NEVER;
      check_offer();
      check_gate();
      check_delay();
      if (refusal_is_given) sleep_asked_at = NEVER;
      refusal_is_given = 0;
    end
  endtask

  // Refusal must be sent within 2 us, and each of our messages ahead of it
  // takes a part of that time. A message on offer when the request arrives may
  // still be sent
  local function void check_offer();
    sideband_packet packet;
    bit is_new = given_vif.monitor_cb.valid === 1 && !is_offering;
    is_offering = given_vif.monitor_cb.valid === 1 &&
                  given_vif.monitor_cb.ready !== 1;
    if (!is_new || sleep_asked_at == NEVER || sleep_asked_at == $realtime)
      return;
    packet = get_offered();
    if (packet.message inside {SidebandMsgLinkMgmtRdiReqLinkError,
                               SidebandMsgLinkMgmtRdiRspLinkError}) return;
    judge_new_word(packet);
  endfunction

  protected virtual function void judge_new_word(sideband_packet packet);
    `AGENT_CHECK_RULE(RequestOutcomeNothingNewBeforeRefusal,
                packet.message == SidebandMsgLinkMgmtRdiRspPmnak,
                ("expected Rsp.PMNAK next, requested %0t ago, actual %s",
                 $realtime - sleep_asked_at, packet.convert2string()))
  endfunction

  local function void check_time();
    if (is_over(failed_at, SHARED_CLOCKS)) begin
      judge_failure(status);
      failed_at = NEVER;
    end
    if (is_over(refused_at, OWN_CLOCKS)) judge_refusal(status);
    if (is_over(granted_at, SHARED_CLOCKS)) judge_exit(status);
    if (is_over(exit_owed_at, SHARED_CLOCKS)) judge_owed_exit(0);
    if (is_over(replaced_at, SHARED_CLOCKS) && !exit_was_asked)
      judge_exit_request(0);
  endfunction

  virtual function void write_event(layer_event item);
    status = item.now.pl_state_sts;
    request = item.now.lp_state_req;
    note_own_request(item);
    case (item.kind)
      LayerEventResetStarted, LayerEventResetEnded: forget();
      LayerEventLinkErrorRaised:                    note_failure();
      LayerEventRequestChanged:                     note_request(item);
      LayerEventStatusChanged:                      note_status(item);
      default:                                      ;
    endcase
  endfunction

  // To leave Active, the PHY requests it from the remote once the stall is
  // acknowledged. Any other change ends the wait
  local function void note_own_request(layer_event item);
    bit was_waiting = own_is_waiting;
    own_is_waiting = status inside {StatusActive, StatusActivePmnak} &&
                 request inside {RequestRetrain, RequestLinkReset,
                                 RequestDisabled} &&
                 item.now.pl_stallreq && item.now.lp_stallack;
    if (own_is_waiting && !was_waiting) asked_in_wait = 0;
    if (!own_is_waiting) own_is_due = 0;
  endfunction

  // Block closes its gate for `pl_trdy` after the acknowledge. It may not
  // send the request until the PHY's transmitter has responded. Directly after
  // the entry into Active the response is still low although the gate is open
  local function void check_gate();
    if (!own_is_waiting || own_is_due || phy_control_vif.ready_gate !== 0 ||
        phy_control_vif.ready_echo !== 0) return;
    own_is_due = 1;
    refusals_before = 0;
    clocks_unoffered = 0;
    is_delay_judged = 0;
    if (asked_in_wait) situation_log::note("requested_to_sleep_before_gate_closed");
  endfunction

  // Delay of the block alone, without the wait for the wires. Another message
  // may go first, and no request is needed if the remote already leaves. An
  // Adapter that changes its request may first get the exit that it requested
  // earlier
  local function void check_delay();
    bit is_offered;
    if (!own_is_due || is_delay_judged || way_out_is_settled) return;
    is_offered = is_leaving(SidebandDirectionToRemote) ||
                 given_vif.monitor_cb.valid === 1 &&
                 get_offered().message inside {
                     SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
                     SidebandMsgLinkMgmtRdiReqDisable};
    if (!is_offered) begin
      if (given_vif.monitor_cb.valid === 1 || sleep_asked_at != NEVER ||
          phy_control_vif.sideband_is_down || is_leaving(SidebandDirectionFromRemote)) return;
      clocks_unoffered++;
      if (clocks_unoffered <= OFFER_CLOCKS) return;
    end
    is_delay_judged = 1;
    judge_delay(is_offered);
  endfunction

  protected virtual function void judge_delay(bit is_offered);
    `AGENT_CHECK_RULE(RequestOutcomeOwnRequestOfferedSoon, is_offered,
                ("expected %s offered within %0d clocks, actual nothing",
                 request_name(request), OFFER_CLOCKS))
  endfunction

  local function bit is_leaving(sideband_direction_e who);
    return has_open(who, SidebandMsgLinkMgmtRdiReqRetrain) ||
           has_open(who, SidebandMsgLinkMgmtRdiReqLinkReset) ||
           has_open(who, SidebandMsgLinkMgmtRdiReqDisable);
  endfunction

  local function sideband_packet get_offered();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    packet.unpack_bits(given_vif.monitor_cb.packet[63:0], 0);
    return packet;
  endfunction

  virtual function void write_left(sideband_packet packet);
    if (packet.direction != SidebandDirectionToRemote || packet.is_stall() || !own_is_due)
      return;
    if (packet.message == SidebandMsgLinkMgmtRdiRspPmnak) begin
      refusals_before++;
      if (refusals_before > 1) judge_own_request(packet);
    end else if (packet.message inside {
        SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
        SidebandMsgLinkMgmtRdiReqDisable}) begin
      judge_own_request(packet);
      if (refusals_before != 0) situation_log::note("refusal_before_request");
      own_is_due = 0;
      own_is_waiting = 0;
    end
  endfunction

  // Rule of the testbench and no limit of the spec. A remote that repeats its
  // PM requests can't block a request of the Adapter
  local function void judge_own_request(sideband_packet packet);
    `AGENT_CHECK_RULE(RequestOutcomeOwnRequestAfterOneRefusal, refusals_before <= 1,
                ("expected %s after one Rsp.PMNAK at most, actual %0d",
                 request_name(request), refusals_before))
  endfunction

  // With the link down there is nothing to overtake
  local function void note_failure();
    bit has_open_request;
    foreach (is_open[who])
      foreach (is_open[who][message]) begin
        overtaken.sample(who, message);
        has_open_request = 1;
      end
    if (has_open_request && failed_at == NEVER && !is_link_down(status))
      failed_at = $realtime;
    refused_at = NEVER;
    forget_exit();
  endfunction

  local function void note_request(layer_event item);
    forget_exit();
    if (status != StatusRetrain ||
        item.past.lp_state_req != RequestActive ||
        !(request inside {RequestLinkReset, RequestDisabled}) ||
        failed_at != NEVER) return;
    exit_goal = state_request_e'(request);
    replaced_at = $realtime;

    // RDI also leaves for "the remote Link partner requesting LinkReset over
    // sideband", and our response to it doesn't end that
    remote_wants_exit = has_open(SidebandDirectionFromRemote, exit_message()) ||
                        is_granted.exists(exit_message());
    replaced.sample(exit_goal,
                    has_open(SidebandDirectionToRemote, SidebandMsgLinkMgmtRdiReqActive));
  endfunction

  local function bit has_open(sideband_direction_e who,
                              sideband_msg_e message);
    return is_open.exists(who) && is_open[who].exists(message);
  endfunction

  local function void note_status(layer_event item);

    // "If the Status is Active.PMNAK, then the Lower Layer transitions to
    // Active upon sampling the Active Request", which isn't an exit from Active
    bit stays_active = item.past.pl_state_sts == StatusActivePmnak &&
                       status == StatusActive;
    if (!is_link_down(item.past.pl_state_sts)) check_agreed();
    if (is_over(failed_at, CROSSING_CLOCKS) && !stays_active ||
        status == StatusLinkError) begin
      if (failed_at != NEVER) judge_failure(status);
      failed_at = NEVER;
    end
    if (linkerror_owed_at != NEVER) follow_linkerror();
    if (item.past.pl_state_sts == StatusLinkError) settle_answer();
    if (exit_owed_at != NEVER) follow_owed_exit();
    if (refused_at != NEVER) judge_refusal(status);
    if (replaced_at != NEVER) follow_exit();

    // Active is only passed through during a move down, and a Retrain has ended
    // nothing else
    //
    // Remote reaches Active first, so its PM request may arrive while RDI
    // still shows Reset. Only a move down ends it
    if (is_link_down(status)) begin
      is_open.delete();
      is_agreed.delete();
      is_granted.delete();
      sleep_asked_at = NEVER;
    end
    if (!(status inside {StatusActive, StatusActivePmnak}))
      way_out_is_settled = 0;
  endfunction

  // "Once {LinkMgmt.RDI.Rsp.Retrain} is received [...] the UCIe Module must
  // transition its RDI to Retrain". For the two others this is a reading of the
  // spec, as the PHY "must initiate the corresponding sideband handshake", and
  // without a response "RDI transitions to LinkError". With the link already
  // down RDI may continue without a response, as the sideband may be lost
  local function void check_agreed();
    sideband_msg_e way_out;
    case (status)
      StatusRetrain:   way_out = SidebandMsgLinkMgmtRdiReqRetrain;
      StatusLinkReset: way_out = SidebandMsgLinkMgmtRdiReqLinkReset;
      StatusDisabled:  way_out = SidebandMsgLinkMgmtRdiReqDisable;
      default:         return;
    endcase
    `AGENT_CHECK_RULE(RequestOutcomeExitAfterHandshake, is_agreed.exists(way_out),
                ("expected a request of the remote for %s or its response to one, actual none",
                 status_name(status)))
    is_agreed.delete(way_out);
  endfunction

  // RDI may pass through Active, and to Disabled through LinkReset. LinkError
  // has priority, and other checkers cover the time after a Retrain. A request
  // that arrives while RDI leaves for another reason is too late
  local function void follow_owed_exit();
    if (status inside {owed_exit, StatusDisabled}) begin
      judge_owed_exit(1);
      return;
    end
    if (status inside {StatusLinkReset, StatusActive, StatusActivePmnak})
      return;
    if (status == StatusReset && is_over(exit_owed_at, CROSSING_CLOCKS))
      judge_owed_exit(0);
    exit_owed_at = NEVER;
  endfunction

  // With the link down no remote may be available for a response, and the
  // sideband may be reset before a response is sent. The request still counts
  protected virtual function void judge_owed_exit(bit is_followed);
    `AGENT_CHECK_RULE(RequestOutcomeRemoteExitFollowed, is_followed,
                ("expected %s, as requested by the remote with the link down, %s",
                 status_name(owed_exit), {"actual ", status_name(status)}))
    exit_owed_at = NEVER;
  endfunction

  local function void owe_exit(sideband_msg_e request);
    bit is_for_disabled = request == SidebandMsgLinkMgmtRdiReqDisable;
    if (!(request inside {SidebandMsgLinkMgmtRdiReqLinkReset,
                          SidebandMsgLinkMgmtRdiReqDisable}) ||
        !(status == StatusReset ||
          status == StatusLinkReset && is_for_disabled)) return;
    if (exit_owed_at == NEVER) exit_owed_at = $realtime;
    else if (!is_for_disabled) return;
    owed_exit = is_for_disabled ? StatusDisabled : StatusLinkReset;
  endfunction

  protected virtual function void judge_failure(logic [3:0] status);
    `AGENT_CHECK_RULE(RequestOutcomeLinkErrorOvertakesRequest, status == StatusLinkError,
                ("expected LinkError next, as either die gave the link up, %s",
                 {"actual ", status_name(status)}))
  endfunction

  local function void owe_linkerror();
    if (linkerror_owed_at != NEVER || !(status inside {
            StatusActive, StatusActivePmnak, StatusRetrain})) return;
    linkerror_owed_at = $realtime;
    clocks_unfollowed = 0;
    exit_came_first = way_out_is_settled || is_leaving(SidebandDirectionToRemote) ||
                      is_leaving(SidebandDirectionFromRemote);
  endfunction

  // "pl_trdy must only be asserted if pl_state_sts is Active", or for a stall
  // in LinkError, and `pl_error` is only valid with RDI in Active. The block
  // therefore closes both gates of the mainband first. They use their own
  // clocks, so the time until one responds after the request doesn't count for
  // the block. The gate for `pl_trdy` can't be closed while it is still
  // opening, as its old response would read as closed. All other clocks count
  local function void check_linkerror();
    if (linkerror_owed_at == NEVER || linkerror_owed_at == $realtime) return;
    if (!(phy_control_vif.receiver_hold === 1 &&
          (phy_control_vif.ready_gate !== phy_control_vif.ready_echo ||
           phy_control_vif.ready_gate === 0 && phy_control_vif.receiver_shut === 0)))
      clocks_unfollowed++;
    if (clocks_unfollowed > CROSSING_CLOCKS ||
        is_over(linkerror_owed_at, SHARED_CLOCKS)) judge_linkerror(0);
  endfunction

  // Move down that started before the request may still appear first
  local function void follow_linkerror();
    if (status == StatusLinkError) judge_linkerror(1);
    else if (is_link_down(status) && exit_came_first) begin
      linkerror_owed_at = NEVER;
      situation_log::note("link_error_requested_as_rdi_went_down");
    end
  endfunction

  // LinkError waits for nothing else, not even for a stall of the Adapter
  protected virtual function void judge_linkerror(bit is_followed);
    `AGENT_CHECK_RULE(RequestOutcomeRemoteLinkErrorFollowed, is_followed,
                ("expected LinkError within %0d clocks of the remote's %s %s",
                 CROSSING_CLOCKS, "request, actual", status_name(status)))
    linkerror_owed_at = NEVER;
  endfunction

  // Too close to the end, or without a sideband, the response can't be sent
  local function void settle_answer();
    if (is_over(answer_owed_at, OWN_CLOCKS) &&
        phy_control_vif.driver_cb.reset === 0 && !phy_control_vif.sideband_is_down)
      judge_answer(0);
    answer_owed_at = NEVER;
  endfunction

  protected virtual function void judge_answer(bit was_sent);
    `AGENT_CHECK_RULE(RequestOutcomeLinkErrorRequestAnswered, was_sent,
                ("expected Rsp.LinkError before RDI leaves LinkError, %s",
                 "actual none"))
  endfunction

  // Remote's retrain or a failure may come first. Only a state that ignores
  // the refusal is an error
  protected virtual function void judge_refusal(logic [3:0] status);
    if (status inside {StatusActive, StatusActivePmnak})
      `AGENT_CHECK_RULE(RequestOutcomePmnakFollowsRefusal, status == StatusActivePmnak,
                  ("expected Active.PMNAK after Rsp.PMNAK, actual %s",
                   status_name(status)))
    refused_at = NEVER;
  endfunction

  // "The lower layer is permitted to transition to the Active state" before it
  // follows the request
  local function void follow_exit();
    if (status inside {StatusActive, StatusRetrain}) return;
    if (status == goal_status()) begin
      if (!exit_was_asked && !remote_wants_exit) judge_exit_request(0);
      if (!exit_was_asked && is_granted.exists(exit_message()))
        situation_log::note("left_for_answered_request");
      judge_exit(status);
    end

    // Remote's own request has taken the link down
    forget_exit();
  endfunction

  local function logic [3:0] goal_status();
    return exit_goal == RequestDisabled ? StatusDisabled : StatusLinkReset;
  endfunction

  protected virtual function void judge_exit(logic [3:0] status);
    `AGENT_CHECK_RULE(RequestOutcomeExitTakenInPlaceOfActive, status == goal_status(),
                ("expected %s, which the Adapter requests, actual %s",
                 status_name(goal_status()), status_name(status)))
    granted_at = NEVER;
  endfunction

  protected virtual function void judge_exit_request(bit was_sent);
    `AGENT_CHECK_RULE(RequestOutcomeExitRequestedInPlaceOfActive, was_sent,
                ("expected a request of the remote for %s, actual nothing",
                 request_name(exit_goal)))
    exit_was_asked = 1;
  endfunction

  virtual function void write_message(sideband_packet packet);
    sideband_message_table messages = sideband_message_table::get();
    if (packet.is_stall() || packet.has_undefined_info() || packet.was_refused)
      return;
    if (messages.is_link_management_request(packet.message))
      note_own_or_remote_request(packet);
    else note_answer(packet);
  endfunction

  // 1 if RDI shows the state that is requested
  local function bit is_followed(sideband_msg_e request);
    case (request)
      SidebandMsgLinkMgmtRdiReqRetrain:   return status == StatusRetrain;
      SidebandMsgLinkMgmtRdiReqLinkReset: return status == StatusLinkReset;
      SidebandMsgLinkMgmtRdiReqDisable:   return status == StatusDisabled;
      default:                            return 0;
    endcase
  endfunction

  local function void note_own_or_remote_request(sideband_packet packet);
    if (packet.message == SidebandMsgLinkMgmtRdiReqLinkError) begin
      if (packet.direction == SidebandDirectionFromRemote) owe_linkerror();
      note_failure();
      is_open.delete();
      way_out_is_settled = 1;
      if (packet.direction == SidebandDirectionFromRemote && answer_owed_at == NEVER)
        answer_owed_at = $realtime;
      return;
    end
    is_open[packet.direction][packet.message] = 1;
    if (packet.direction == SidebandDirectionFromRemote) begin
      is_agreed[packet.message] = 1;
      if (is_followed(packet.message))
        situation_log::note({"requested_again_in_", status_name(status)});
    end
    if (packet.direction == SidebandDirectionFromRemote && packet.message inside {
            SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2}) begin
      sleep_asked_at = $realtime;
      asked_in_wait |= own_is_waiting;
    end
    if (packet.direction == SidebandDirectionFromRemote) owe_exit(packet.message);
    remote_wants_exit |= replaced_at != NEVER &&
                         packet.message == exit_message() &&
                         packet.direction == SidebandDirectionFromRemote;
    if (replaced_at != NEVER && packet.message == exit_message() &&
        packet.direction == SidebandDirectionToRemote && !exit_was_asked)
      judge_exit_request(1);
  endfunction

  local function sideband_msg_e exit_message();
    return exit_goal == RequestDisabled ? SidebandMsgLinkMgmtRdiReqDisable
                                         : SidebandMsgLinkMgmtRdiReqLinkReset;
  endfunction

  local function void note_answer(sideband_packet packet);
    sideband_direction_e asking =
        packet.direction == SidebandDirectionToRemote
            ? SidebandDirectionFromRemote : SidebandDirectionToRemote;
    bit had_request;
    if (packet.message == SidebandMsgLinkMgmtRdiRspLinkError) begin
      if (packet.direction == SidebandDirectionToRemote && answer_owed_at != NEVER) begin
        judge_answer(1);
        answer_owed_at = NEVER;
      end
      return;
    end
    if (packet.direction == SidebandDirectionToRemote &&
        packet.message == SidebandMsgLinkMgmtRdiRspPmnak) refusal_is_given = 1;
    refusals_sent += packet.message == SidebandMsgLinkMgmtRdiRspPmnak &&
                     packet.direction == SidebandDirectionToRemote;
    if (!is_open.exists(asking)) return;
    foreach (is_open[asking][message])
      if (sideband_message_table::get().answers(packet.message, message)) begin
        is_open[asking].delete(message);
        if (packet.direction == SidebandDirectionToRemote && status inside {
                StatusActive, StatusActivePmnak, StatusRetrain} &&
            !is_followed(message)) is_granted[message] = 1;
        if (is_followed(message)) begin
          if (packet.direction == SidebandDirectionToRemote) is_agreed.delete(message);
          else situation_log::note({"answer_after_", status_name(status)});
        end else if (packet.direction == SidebandDirectionFromRemote) is_agreed[message] = 1;
        had_request = 1;
        break;
      end

    // Response to a Retrain request may arrive when RDI already shows
    // Retrain
    if (had_request && (packet.message inside {SidebandMsgLinkMgmtRdiRspLinkReset,
                                               SidebandMsgLinkMgmtRdiRspDisable} ||
                        packet.message == SidebandMsgLinkMgmtRdiRspRetrain &&
                        status != StatusRetrain)) way_out_is_settled = 1;
    if (packet.direction != SidebandDirectionFromRemote || !had_request) return;
    if (packet.message == SidebandMsgLinkMgmtRdiRspPmnak && status == StatusActive)
      refused_at = $realtime;
    if (replaced_at != NEVER && sideband_message_table::get().answers(
            packet.message, exit_message()))
      granted_at = $realtime;
  endfunction

  // Called by a test that sent one PM request on a new link, with the number of
  // responses received. An earlier request must not add one
  virtual function void judge_new_refusal(int unsigned count);
    `AGENT_CHECK_RULE(RequestOutcomeSleepRefusedOnce, count == 1,
                ("expected one Rsp.PMNAK for the request, actual %0d", count))
  endfunction
endclass
