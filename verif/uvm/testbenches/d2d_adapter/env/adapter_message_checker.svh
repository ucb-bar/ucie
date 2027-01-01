typedef enum int {
  AdapterMessageActiveRequestAfterRdi,
  AdapterMessageActiveRequestAfterPresence,
  AdapterMessageActiveRequestHasCause,
  AdapterMessageActiveRequestOnce,
  AdapterMessageActiveResponseAfterRdi,
  AdapterMessageActiveResponseAfterReceiver,
  AdapterMessageActiveAfterHandshake,
  AdapterMessageExitNegotiated,
  AdapterMessageExitRequestHasCause,
  AdapterMessageAgreedExitTaken,
  AdapterMessageResetBitHasNoEffect,
  AdapterMessagePmRequestRefused,
  AdapterMessagePmRefusalNotEarly,
  AdapterMessagePmRefusalInTime,
  AdapterMessagePmRefusedAtOnceInRetrain,
  AdapterMessagePmStateNeverEntered,
  AdapterMessageParityFeatureRefused,
  AdapterMessageParityFeatureAnswered,
  AdapterMessageNoErrorMessage,
  AdapterMessageResponseTimeoutHasCause,
  AdapterMessageResponseTimeoutNotEarly,
  AdapterMessageResponseWaitEndsInTime,
  AdapterMessageUnsentRequestTimesOut,
  AdapterMessageNoTimeoutAfterExitAnswer,
  AdapterMessageOnePassThroughActive
} adapter_message_rule_e;

// Checks which messages the Adapter sends to the remote and when, by the state
// of FDI and RDI
class adapter_message_checker extends
    adapter_checker #(adapter_message_rule_e);
  // PHY returns the credits that the answers to the remote need
  layer_link_status rdi_link;

  `uvm_component_utils(adapter_message_checker)

  // Progress of the Active entry, which restarts whenever RDI or FDI leaves
  // Active
  local bit response_sent;
  local bit response_received;
  local timed_condition is_handshake_done;
  local bit request_sent;
  local bit nop_seen;
  local timed_condition is_asked;
  local timed_condition is_present;
  local timed_condition receiver_is_open;

  // All conditions for an Active request or for the answer to one. A message
  // may leave later than that, and each time counts for one message
  local timed_condition may_request;
  local timed_condition may_answer;

  // Request left before the last Retrain. Its answer only makes room for
  // the next request
  local bit active_is_old;

  // Last time FDI was in Active
  local realtime fdi_was_up_at = -1s;

  // Indexed by the target state. `is_negotiated` is set when the two dies
  // agreed on it, `is_wanted` when this side requests it
  local bit is_negotiated[state_status_e];
  local bit was_on_rdi[state_status_e];
  local bit is_wanted[state_status_e];

  // Requested by the remote on this link, and our answer hasn't left yet
  local bit owes_exit_answer[state_status_e];

  // Our answer left while FDI was above that state, so FDI has yet to enter it
  local state_status_e answered_exit;
  local bit has_exit_to_follow;
  local realtime exit_answer_began;

  // "The lower layer is permitted to transition through Active State, and when
  // it does, Active state exit conditions apply." The remote's answer for
  // Active may cross our answer for the exit. Kept until FDI has been down
  protected bit has_passed_active;

  // Start of our last {Req.Active} and {Rsp.Active}
  local realtime active_sent_at[sideband_msg_e];

  // Time at which both dies know of the requested exit
  local realtime exit_agreed_at = adapter_env_config::NEVER;

  // Set until one of the interfaces is down. The Active entry isn't needed any
  // more
  local bit is_going_down;

  // Remote has answered our exit request
  local bit exit_was_granted;

  // Time at which our answer to a request for LinkReset or Disabled left on
  // this link
  local realtime exit_answered_at = adapter_env_config::NEVER;

  // Time at which the first answer of either die was sent on this link. The
  // time for the exit restarts if FDI passes through Active first, but both
  // dies already know of the exit then
  local realtime exit_first_agreed_at = adapter_env_config::NEVER;

  // Our requests without an answer yet
  local stallable_wait waits[sideband_msg_e];

  // Our requests that are due and can't leave without a credit
  local stallable_wait unsent[sideband_msg_e];

  // Waits for a request that has just left. The design may have timed out in
  // the clocks before, although RDI only shows it now
  local stallable_wait sent_waits[sideband_msg_e];
  local realtime sent_at[sideband_msg_e];

  // FDI withdrew its request for Active meanwhile. Our request may leave then
  // but doesn't have to
  local bit active_was_withdrawn;

  // Software holds the registers of the link in reset, which is no request for
  // LinkReset. No other source requests an exit from Active meanwhile
  local bit watches_reset_bit;
  local realtime reset_bit_fell_at = -1s;

  // Our answered requests with the time of the answer. The Adapter may time out
  // in the clocks before it samples the answer
  local stallable_wait answered_waits[sideband_msg_e];
  local realtime answered_at[sideband_msg_e];

  // Our Active request was answered, and the remote hasn't sent its own yet
  local bit waits_for_remote;
  local bit remote_asked;
  local realtime remote_asked_at;
  local bit owes_answer;

  // Runs from our Active request until the remote's request, whether ours is
  // answered or not
  local stallable_wait wait_for_request;

  // Adapter has requested LinkError and all its waits have ended, however
  // long the PHY takes to enter it
  local bit has_given_up;

  // Waits that were reported as timeouts while RDI is still in Active. A longer
  // timeout applies to these as well. The report has to fall then, and rises
  // again at the new time unless an answer or the end of the link is first
  local stallable_wait given_up[sideband_msg_e];
  local stallable_wait reopened[sideband_msg_e];
  local bit remote_request_given_up;
  local bit remote_request_reopened;
  local adapter_settings_s last_settings;
  local adapter_reports_s last_reports;
  local realtime time_written_at;
  local int unsigned times_written;

  local int unsigned waits_together;

  // Number of exits that are only explained by a state of RDI while FDI was
  // held in LinkError
  local int unsigned exits_excused;
  local int unsigned unsent_together;

  // PM request of the remote. The time only counts in Active
  local bit pm_is_open;
  local bit pm_left_active;

  // PM request arrived while FDI was in Retrain, and not in the clocks in
  // which FDI left it
  local bit pm_met_retrain;

  // It arrived one clock too early to belong to Active
  local bit pm_met_last_clock;
  local realtime pm_came_at;
  local int unsigned pm_credit_clocks;
  local state_timer pm_timer;
  local bit parity_is_open;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    pm_timer = new();
    wait_for_request = new();
    is_handshake_done = timed_condition::type_id::create("is_handshake_done");
    is_asked = timed_condition::type_id::create("is_asked");
    is_present = timed_condition::type_id::create("is_present");
    receiver_is_open = timed_condition::type_id::create("receiver_is_open");
    may_request = timed_condition::type_id::create("may_request");
    may_answer = timed_condition::type_id::create("may_answer");
  endfunction

  virtual function string rule_name(adapter_message_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    is_handshake_done.restart();
    is_asked.restart();
    is_present.restart();
    receiver_is_open.restart();
    may_request.restart();
    may_answer.restart();
    is_negotiated.delete();
    exit_agreed_at = adapter_env_config::NEVER;
    exit_answered_at = adapter_env_config::NEVER;
    exit_first_agreed_at = adapter_env_config::NEVER;
    was_on_rdi.delete();
    is_wanted.delete();
    owes_exit_answer.delete();
    has_exit_to_follow = 0;
    has_passed_active = 0;
    active_sent_at.delete();
    unsent.delete();
    watches_reset_bit = 0;
    has_given_up = 0;
    is_going_down = 0;
    forget_link();
    start_state();
  endfunction

  local function void note_conditions();
    is_handshake_done.set(response_sent && response_received);
    may_request.set(link.rdi_active.holds() && is_present.holds() &&
                    is_asked.holds() && !request_sent && !is_going_down &&
                    !waits.exists(SidebandMsgLinkMgmtAdapter0ReqActive));
    may_answer.set(link.rdi_active.holds() && receiver_is_open.holds() &&
                   owes_answer);
    active_was_withdrawn |= link.fdi_request != RequestActive;
    note_unsent(SidebandMsgLinkMgmtAdapter0ReqActive, may_request.holds());
    note_unsent(SidebandMsgLinkMgmtAdapter0ReqLinkReset, owes_exit(StatusLinkReset));
    note_unsent(SidebandMsgLinkMgmtAdapter0ReqDisable, owes_exit(StatusDisabled));
  endfunction

  // Remote and the Protocol Layer have completed their part of the Active
  // entry, and the next step belongs to the Adapter. The first step is the
  // request on RDI, which an observed request of FDI starts even if it is
  // withdrawn. Later steps may be dropped after a withdrawal
  function bit owes_step_to_active(logic [3:0] rdi_request);
    if (may_answer.holds()) return 1;
    if (is_link_down(link.rdi) && link.fdi == StatusReset)
      return is_asked.holds() && rdi_request != RequestActive &&
             link.fdi_request inside {RequestActive, RequestNop};
    return link.fdi_request == RequestActive &&
           (may_request.holds() ||
            is_handshake_done.holds() && !is_active(link.fdi) &&
            link.rdi_active.holds() && !is_going_down);
  endfunction

  // Remote hasn't requested the exit, and FDI isn't in that state. An exit
  // request doesn't depend on the parameter exchange, so it is due in Reset as
  // well
  local function bit owes_exit(state_status_e target);
    bit is_asked = target == StatusDisabled ?
                   link.fdi_request == RequestDisabled :
                   link.fdi_request == RequestLinkReset;
    return is_asked && (is_active(link.fdi) || link.fdi == StatusReset) &&
           link.rdi_active.holds() &&
           !is_negotiated.exists(StatusLinkReset) &&
           !is_negotiated.exists(StatusDisabled) &&
           !waits.exists(SidebandMsgLinkMgmtAdapter0ReqLinkReset) &&
           !waits.exists(SidebandMsgLinkMgmtAdapter0ReqDisable);
  endfunction

  // Spec only limits the time of the answer to a request. A timeout for a
  // request that never leaves is a choice of this design, as the Adapter would
  // wait forever otherwise
  local function void note_unsent(sideband_msg_e request, bit is_due);
    if (is_due && !unsent.exists(request)) begin
      unsent[request] = new();
      if (request == SidebandMsgLinkMgmtAdapter0ReqActive)
        active_was_withdrawn = link.fdi_request != RequestActive;
    end
    if (is_due || !unsent.exists(request)) return;
    if (request == SidebandMsgLinkMgmtAdapter0ReqActive && active_was_withdrawn) begin
      unsent.delete(request);
      return;
    end
    `AGENT_CHECK_RULE(AdapterMessageUnsentRequestTimesOut,
                unsent[request].elapsed() <= cfg.latest(cfg.handshake_timeout),
                ("expected %s sent or given up within %0t, actual %0t",
                 request.name(), cfg.latest(cfg.handshake_timeout),
                 unsent[request].elapsed()))
    sent_waits[request] = unsent[request];
    sent_at[request] = $realtime;
    unsent.delete(request);
  endfunction

  local function void forget_link();
    forget_handshake();
    waits.delete();
    answered_waits.delete();
    sent_waits.delete();
    given_up.delete();
    reopened.delete();
    pm_is_open = 0;
    parity_is_open = 0;
  endfunction

  local function void forget_handshake();
    response_sent = 0;
    response_received = 0;
    waits_for_remote = 0;
    remote_asked = 0;
    request_sent = 0;
    owes_answer = 0;
    active_is_old = 0;
    waits.delete(SidebandMsgLinkMgmtAdapter0ReqActive);
    given_up.delete(SidebandMsgLinkMgmtAdapter0ReqActive);
    reopened.delete(SidebandMsgLinkMgmtAdapter0ReqActive);
    remote_request_given_up = 0;
    remote_request_reopened = 0;
    note_conditions();
  endfunction

  // Active entry restarts with a Retrain, and an open request of ours stays
  // open with its time. "The source of these messages must only have one
  // outstanding request at a time". A request of the remote stays valid until
  // it has our answer, which counts until FDI has been in Active
  local function void start_handshake_over();
    if (is_active(link.fdi)) response_sent = 0;
    response_received = 0;
    waits_for_remote = 0;
    remote_asked = owes_answer || response_sent;
    request_sent = 0;
    remote_request_given_up = 0;
    remote_request_reopened = 0;
    active_is_old = waits.exists(SidebandMsgLinkMgmtAdapter0ReqActive);
    note_conditions();
  endfunction

  // Reset and Retrain only end after a request for Active that follows NOP
  local function void start_state();
    nop_seen = 0;
    is_asked.set(0);
    note_request();
  endfunction

  local function void note_request();
    if (link.fdi_request == RequestNop) nop_seen = 1;
    if (link.fdi_request == RequestActive && nop_seen) is_asked.set(1);
    note_conditions();
    if (link.fdi_request == RequestLinkReset) is_wanted[StatusLinkReset] = 1;
    if (link.fdi_request == RequestDisabled) is_wanted[StatusDisabled] = 1;
  endfunction

  // PHYs agreed on an exit that RDI shows, and FDI has to follow it. Every
  // request stays open through a Retrain with its time running, as the spec
  // doesn't stop that time
  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    drop_reset_watch();
    if (link.rdi inside {StatusLinkReset, StatusDisabled}) begin
      is_wanted[state_status_e'(link.rdi)] = 1;
      is_negotiated[state_status_e'(link.rdi)] = 1;
      was_on_rdi[state_status_e'(link.rdi)] = 1;
    end
    note_conditions();
    if (is_active(link.rdi)) return;
    check_waits();
    check_reopened_waits();
    has_given_up = 0;
    settle_answered_exit();
    if (is_link_down(link.rdi)) is_going_down = 0;
    if (is_link_down(link.rdi)) forget_link();
    else start_handshake_over();
  endfunction

  virtual function void note_fdi_event(layer_event item);
    if (item.kind == LayerEventRequestChanged) drop_reset_watch();
    case (item.kind)
      LayerEventRequestChanged: note_request();
      LayerEventPresenceChanged: is_present.set(item.now.pl_inband_pres);
      LayerEventReceiverOpened: receiver_is_open.set(1);

      // Closing receiver would make an earlier answer for Active wrong
      LayerEventReceiverClosing: begin
        if (may_answer.holds())
          situation_log::note("receiver_shuts_before_active_answer");
        receiver_is_open.set(0);
      end
      default: ;
    endcase
    note_conditions();
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    follow_reset_bit(item);
    note_conditions();
    last_settings = item.settings;
    last_reports = item.reports;
    if (item.is_time_changed()) begin
      time_written_at = $realtime;
      times_written++;
    end
    if (item.is_time_extended()) reopen_waits();
    if (!item.is_timeout()) return;
    if (is_for_active(item)) judge_time_after_answer();
    if (item.reports.timeout_reason == AdapterTimeoutResponse)
      check_response_timeout(item.reports.timeout_waited_for);
    if (item.reports.timeout_reason == AdapterTimeoutActiveEntry)
      check_timeout(SidebandMsgLinkMgmtAdapter0ReqActive,
                    lacks_request(cfg.crossing_time()) ? wait_for_request :
                    find_unsent(SidebandMsgLinkMgmtAdapter0ReqActive));
  endfunction

  local function bit is_for_active(adapter_register_event item);
    return item.reports.timeout_reason == AdapterTimeoutActiveEntry ||
           item.reports.timeout_reason == AdapterTimeoutResponse &&
           item.reports.timeout_waited_for == AdapterWaitedForActive;
  endfunction

  protected virtual function bit exit_answer_has_left();
    return exit_answered_at != adapter_env_config::NEVER &&
           exit_answered_at >= link.link_since;
  endfunction

  // Adapter knows that its own answer is being sent, so no extra clock is
  // allowed. Conditions that only apply to Active end with it
  local function void judge_time_after_answer();
    `AGENT_CHECK_RULE(AdapterMessageNoTimeoutAfterExitAnswer, !exit_answer_has_left(),
                ("expected no timeout for Active once our answer had left, %s",
                 $sformatf("actual one %0t later",
                           $realtime - exit_answered_at)))
  endfunction

  local function void follow_reset_bit(adapter_register_event item);
    end_reset_watch();
    if (item.settings.link_reset && !item.past_settings.link_reset)
      watches_reset_bit = is_active(link.rdi) && is_active(link.fdi) &&
                          link.fdi_request == RequestActive &&
                          is_negotiated.size() == 0 && waits.size() == 0;
    if (item.settings.link_reset) reset_bit_fell_at = adapter_env_config::NEVER;
    else if (item.past_settings.link_reset) reset_bit_fell_at = $realtime;
    if (item.is_timeout() || item.reports.remote_access_timeout ||
        item.settings.retrain || item.settings.fatal_error ||
        item.settings.link_down_error) watches_reset_bit = 0;
  endfunction

  local function bit had_reset_bit();
    return $realtime < reset_bit_fell_at + cfg.reaction_time();
  endfunction

  // Reset bit has been set and cleared, and the time for all its effects
  // has ended
  local function void end_reset_watch();
    if (!watches_reset_bit || had_reset_bit()) return;
    void'(evaluate(AdapterMessageResetBitHasNoEffect, 1));
    watches_reset_bit = 0;
  endfunction

  local function void blame_reset_bit(string what);
    end_reset_watch();
    if (!watches_reset_bit) return;
    `AGENT_CHECK_RULE(AdapterMessageResetBitHasNoEffect, 0,
                ("expected the link untouched by ucieLinkReset, actual %s",
                 what))
    watches_reset_bit = 0;
  endfunction

  // From here on there may be another cause
  local function void drop_reset_watch();
    end_reset_watch();
    watches_reset_bit = 0;
  endfunction

  local function void check_response_timeout(logic [2:0] waited_for);
    sideband_msg_e request = SidebandMsgUndefined;
    case (waited_for)
      AdapterWaitedForActive:    request = SidebandMsgLinkMgmtAdapter0ReqActive;
      AdapterWaitedForL1:        request = SidebandMsgLinkMgmtAdapter0ReqL1;
      AdapterWaitedForL2:        request = SidebandMsgLinkMgmtAdapter0ReqL2;
      AdapterWaitedForLinkReset: request = SidebandMsgLinkMgmtAdapter0ReqLinkReset;
      AdapterWaitedForDisabled:  request = SidebandMsgLinkMgmtAdapter0ReqDisable;
      default:                   ;
    endcase
    check_timeout(request, find_wait(request, cfg.crossing_time()));
  endfunction

  local function stallable_wait find_wait(sideband_msg_e request,
                                          realtime crossing);
    if (waits.exists(request))
      return had_ended_unsent(request, crossing) ? sent_waits[request]
                                                 : waits[request];
    if (answered_waits.exists(request) &&
        $realtime - answered_at[request] <= crossing)
      return answered_waits[request];
    if (reopened.exists(request)) return reopened[request];
    return find_unsent(request);
  endfunction

  // Time was over in the clocks in which the request left
  local function bit had_ended_unsent(sideband_msg_e request,
                                      realtime crossing);
    return sent_waits.exists(request) &&
           $realtime - sent_at[request] <= crossing &&
           sent_waits[request].given_up_after(crossing, sent_at[request]) >=
           cfg.earliest(cfg.handshake_timeout);
  endfunction

  local function stallable_wait find_unsent(sideband_msg_e request);
    return unsent.exists(request) ? unsent[request] : null;
  endfunction

  local function bit lacks_request(realtime crossing);
    return (waits_for_remote || remote_request_reopened) &&
           (!remote_asked || $realtime - remote_asked_at <= crossing);
  endfunction

  local function void reopen_waits();
    foreach (given_up[request]) reopened[request] = given_up[request];
    given_up.delete();
    if (remote_request_given_up && !remote_asked) remote_request_reopened = 1;
    remote_request_given_up = 0;
    if (reopened.size() == 0 && !remote_request_reopened) return;
    situation_log::note("time_extended_after_timeout");
    fork
      check_report_withdrawn(times_written);
    join_none
  endfunction

  // Report that is still high after the withdrawal time counts for the new
  // timeout, which may have ended at the time of the write
  local task check_report_withdrawn(int unsigned written);
    sideband_msg_e reported[$];
    #(cfg.crossing_time());
    if (times_written != written || !last_reports.timeout_valid) return;
    foreach (reopened[request])
      if (last_reports.timeout_reason == AdapterTimeoutResponse &&
          last_reports.timeout_waited_for == waited_for(request))
        reported.push_back(request);
    foreach (reported[i]) begin
      check_new_time(reported[i], reopened[reported[i]]);
      given_up[reported[i]] = reopened[reported[i]];
      reopened.delete(reported[i]);
    end
    if (last_reports.timeout_reason != AdapterTimeoutActiveEntry ||
        !remote_request_reopened || remote_asked) return;
    check_new_time(SidebandMsgLinkMgmtAdapter0ReqActive, wait_for_request);
    remote_request_given_up = 1;
    remote_request_reopened = 0;
  endtask

  local function void check_new_time(sideband_msg_e request,
                                     stallable_wait present);
    `AGENT_CHECK_RULE(AdapterMessageResponseTimeoutNotEarly,
                present.given_up_after(cfg.crossing_time()) >=
                cfg.earliest(written_time()),
                ("expected no report after %s until the new time %0t, %s",
                 request.name(), written_time(),
                 $sformatf("actual one after %0t", present.elapsed())))
  endfunction

  local function realtime written_time();
    return last_settings.timeout_cycles * cfg.clock_period;
  endfunction

  // A shorter time may already have ended at the write
  local function void check_reopened_wait(sideband_msg_e request,
                                          stallable_wait past);
    realtime limit = cfg.latest(written_time());
    realtime since_write = $realtime - time_written_at;
    `AGENT_CHECK_RULE(AdapterMessageResponseWaitEndsInTime,
                past.elapsed() <= limit || since_write <=
                cfg.TIMER_TO_REPORT_CLOCKS * cfg.clock_period,
                ("expected the timeout of %s again within %0t, actual %0t",
                 request.name(), limit, past.elapsed()))
  endfunction

  local function void check_reopened_waits();
    foreach (reopened[request]) check_reopened_wait(request, reopened[request]);
    if (remote_request_reopened && !remote_asked)
      check_reopened_wait(SidebandMsgLinkMgmtAdapter0ReqActive, wait_for_request);
  endfunction

  // After the answer to Req.Active the wait for the remote's request continues
  local function void end_given_up(sideband_msg_e request);
    if (request == SidebandMsgLinkMgmtAdapter0ReqActive && !active_is_old) begin
      remote_request_given_up |= given_up.exists(request);
      remote_request_reopened |= reopened.exists(request);
    end
    given_up.delete(request);
    if (!reopened.exists(request)) return;
    check_reopened_wait(request, reopened[request]);
    answered_waits[request] = reopened[request];
    answered_at[request] = $realtime;
    reopened.delete(request);
  endfunction

  // Lists the waits that have reached the timeout. RDI shows LinkError a clock
  // after the Adapter gave up. The list has the waits that may have timed out,
  // or with the other time limit those that must have
  function void list_timeouts(ref adapter_timeout_s found[$],
                              input realtime wanted = 0);
    realtime due = wanted == 0 ? cfg.earliest(cfg.handshake_timeout) : wanted;
    realtime crossing = cfg.crossing_time() + cfg.clock_period;
    foreach (waits[request])
      if (waits[request].given_up_after(crossing) >= due)
        found.push_back('{reason: AdapterTimeoutResponse,
                          waited_for: waited_for(request)});
    foreach (answered_waits[request])
      if (!waits.exists(request) &&
          $realtime - answered_at[request] <= crossing &&
          answered_waits[request].given_up_after(
              crossing, seen_answered_at(request)) >= due)
        found.push_back('{reason: AdapterTimeoutResponse,
                          waited_for: waited_for(request)});

    // Request that the Protocol Layer withdrew may have been dropped as well
    foreach (unsent[request])
      if (unsent[request].given_up_after(crossing) >= due &&
          !(wanted != 0 && active_was_withdrawn &&
            request == SidebandMsgLinkMgmtAdapter0ReqActive))
        found.push_back('{reason: AdapterTimeoutResponse,
                          waited_for: waited_for(request)});

    foreach (sent_waits[request])
      if ($realtime - sent_at[request] <= crossing &&
          sent_waits[request].given_up_after(crossing, sent_at[request]) >= due)
        found.push_back('{reason: AdapterTimeoutResponse,
                          waited_for: waited_for(request)});

    // These waits were reported before, so the log already holds a timeout
    // unless software has cleared it
    foreach (reopened[request])
      if (wanted == 0 && reopened[request].given_up_after(crossing) >= due)
        found.push_back('{reason: AdapterTimeoutResponse,
                          waited_for: waited_for(request)});
    if (lacks_request(crossing) && (wanted == 0 || waits_for_remote) &&
        wait_for_request.given_up_after(crossing) >= due)
      found.push_back('{reason: AdapterTimeoutActiveEntry,
                        waited_for: AdapterWaitedForActive});
  endfunction

  // Answer ends the wait as it arrives, so the design can only have timed
  // out before it could sample the answer
  local function realtime seen_answered_at(sideband_msg_e request);
    return answered_at[request] + cfg.stages_in * cfg.clock_period;
  endfunction

  local function adapter_waited_for_e waited_for(sideband_msg_e request);
    case (request)
      SidebandMsgLinkMgmtAdapter0ReqL1:        return AdapterWaitedForL1;
      SidebandMsgLinkMgmtAdapter0ReqL2:        return AdapterWaitedForL2;
      SidebandMsgLinkMgmtAdapter0ReqLinkReset: return AdapterWaitedForLinkReset;
      SidebandMsgLinkMgmtAdapter0ReqDisable:   return AdapterWaitedForDisabled;
      default:                                 return AdapterWaitedForActive;
    endcase
  endfunction

  local function void check_timeout(sideband_msg_e request,
                                    stallable_wait past);
    realtime ended_at = $realtime;
    `AGENT_CHECK_RULE(AdapterMessageResponseTimeoutHasCause, past != null,
                ("expected a timeout only of an open wait, actual %s",
                 request.name()))
    if (past == null) return;
    if (!waits.exists(request) && past != find_unsent(request) &&
        answered_waits.exists(request) && past == answered_waits[request])
      ended_at = seen_answered_at(request);
    `AGENT_CHECK_RULE(AdapterMessageResponseTimeoutNotEarly,
                past.given_up_after(cfg.crossing_time(), ended_at) >=
                cfg.earliest(cfg.handshake_timeout),
                ("expected at least %0t after %s, actual %0t",
                 cfg.handshake_timeout, request.name(), past.elapsed()))
    if (past == find_unsent(request)) begin
      note_unsent(request, 0);
      given_up[request] = past;
      return;
    end
    if (is_reopened(request, past)) begin
      situation_log::note("timeout_reported_again");
      check_reopened_wait(request, past);
    end else check_wait(request, past);

    // Wait has ended, though RDI shows it some clocks later
    waits.delete(request);
    reopened.delete(request);
    remote_request_reopened = 0;
    waits_for_remote = 0;
    if (past == wait_for_request) remote_request_given_up = 1;
    else if (!answered_waits.exists(request) ||
             past != answered_waits[request]) given_up[request] = past;
  endfunction

  local function bit is_reopened(sideband_msg_e request,
                                 stallable_wait past);
    if (past == wait_for_request) return remote_request_reopened;
    return reopened.exists(request) && past == reopened[request];
  endfunction

  local function void check_waits();
    if (has_given_up) return;
    foreach (waits[request]) check_wait(request, waits[request]);
    if (waits_for_remote && !remote_asked)
      check_wait(SidebandMsgLinkMgmtAdapter0ReqActive, wait_for_request);
    if (pm_is_open) begin
      check_pm_time($realtime);
      check_pm_in_retrain($realtime);
    end
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      watch_refusals();
    join
  endtask

  // Missing PMNAK blocks the test, so this task checks the time while it runs
  local task watch_refusals();
    forever begin
      #(cfg.pm_watch_time);
      if (!pm_is_open ||
          pm_timer.elapsed() <= cfg.pm_answer_limit + cfg.clock_period)
        continue;
      check_pm_time($realtime);
      pm_is_open = 0;
    end
  endtask

  local function void check_wait(sideband_msg_e request,
                                 stallable_wait present);
    `AGENT_CHECK_RULE(AdapterMessageResponseWaitEndsInTime,
                present.elapsed() <= cfg.latest(cfg.handshake_timeout),
                ("expected the wait after %s to end within %0t, actual %0t",
                 request.name(), cfg.latest(cfg.handshake_timeout),
                 present.elapsed()))
  endfunction

  virtual function void note_message(sideband_packet packet);
    note_agreed_exit(packet);
    if (packet.direction == SidebandDirectionFromRemote && link.is_lost_in_retrain() &&
        !packet.is_stall()) note_after_loss(packet.message);
    if (packet.direction == SidebandDirectionToRemote) begin
      if (packet.message inside {SidebandMsgLinkMgmtAdapter0ReqActive,
                                 SidebandMsgLinkMgmtAdapter0RspActive} &&
          !packet.is_stall())
        active_sent_at[packet.message] = packet.start_time;
      note_exit_answer(packet);
      check_sent(packet);
    end else hear(packet);
  endfunction

  // Rules on RDI's state and on the handshake ensure that these messages
  // have no effect
  local function void note_after_loss(sideband_msg_e message);
    case (message)
      SidebandMsgLinkMgmtAdapter0RspActive:
        if (waits.exists(SidebandMsgLinkMgmtAdapter0ReqActive))
          situation_log::note("answer_in_lost_retrain");
      SidebandMsgLinkMgmtAdapter0ReqLinkReset, SidebandMsgLinkMgmtAdapter0ReqDisable:
        situation_log::note("exit_request_in_lost_retrain");
      default: ;
    endcase
  endfunction

  // Late message may still have caused the exit
  local function void hear(sideband_packet packet);
    sideband_msg_e answered[$];
    if (packet.message inside {SidebandMsgLinkMgmtAdapter0ReqLinkReset,
                               SidebandMsgLinkMgmtAdapter0ReqDisable})
      drop_reset_watch();

    // Answer removes its request from the list, so the list is read first
    foreach (waits[request])
      if (sideband_message_table::get().answers(packet.message, request))
        answered.push_back(request);
    note_open_together(waits.size(), 0);
    foreach (answered[i]) hear_answer(packet, answered[i]);
    hear_late_answer(packet);
    case (packet.message)
      // Stall form only extends the wait
      SidebandMsgLinkMgmtAdapter0ReqActive:
        if (packet.is_stall()) wait_for_request.note_stall();
        else begin
          remote_asked = 1;
          remote_asked_at = $realtime;
          owes_answer = 1;
          note_conditions();
        end
      SidebandMsgLinkMgmtAdapter0RspActive:
        if (!packet.is_stall()) begin
          response_received = is_active(link.rdi) && !active_is_old;
          active_is_old = 0;
          note_conditions();
        end
      SidebandMsgLinkMgmtAdapter0ReqLinkReset, SidebandMsgLinkMgmtAdapter0RspLinkReset:
        if (!packet.is_stall()) note_exit_message(packet, StatusLinkReset);
      SidebandMsgLinkMgmtAdapter0ReqDisable, SidebandMsgLinkMgmtAdapter0RspDisable:
        if (!packet.is_stall()) note_exit_message(packet, StatusDisabled);

      // Answer to a request of an old link isn't expected
      SidebandMsgLinkMgmtAdapter0ReqL1, SidebandMsgLinkMgmtAdapter0ReqL2:
        if (!link.was_lost(packet)) begin
          pm_is_open = 1;
          pm_left_active = !is_active(link.fdi);
          pm_timer.restart();
          pm_met_retrain = link.fdi === StatusRetrain;
          pm_met_last_clock = 0;
          pm_came_at = $realtime;
          pm_credit_clocks = rdi_link.clocks_with_credit;
        end
      SidebandMsgParityFeatureReq: parity_is_open |= !link.was_lost(packet);
      default: ;
    endcase
  endfunction

  local function void hear_late_answer(sideband_packet packet);
    stallable_wait late[sideband_msg_e] = given_up;
    foreach (reopened[request]) late[request] = reopened[request];
    foreach (late[request])
      if (sideband_message_table::get().answers(packet.message, request)) begin
        if (packet.is_stall()) late[request].note_stall();
        else end_given_up(request);
      end
  endfunction

  // Counts how often more than one wait was open as one of them ended
  local function void note_open_together(int unsigned waiting,
                                         int unsigned unsent_yet);
    waits_together += waiting > 1;
    unsent_together += unsent_yet > 1;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("rule_excused", $sformatf(
        "%s excused %0d", rule_id(AdapterMessageExitNegotiated),
        exits_excused), UVM_LOW)
    if (waits_together != 0 || unsent_together != 0)
      `uvm_info("open_together", $sformatf(
          "%0d messages arrived with more than one request open, %0d unsent",
          waits_together, unsent_together), UVM_LOW)
  endfunction

  // Stall restarts the wait
  local function void hear_answer(sideband_packet packet,
                                  sideband_msg_e request);
    if (packet.is_stall()) begin
      waits[request].note_stall();
      return;
    end
    check_wait(request, waits[request]);
    answered_waits[request] = waits[request];
    answered_at[request] = $realtime;
    waits.delete(request);
    if (request == SidebandMsgLinkMgmtAdapter0ReqActive)
      waits_for_remote = !active_is_old;
  endfunction

  local function void check_sent(sideband_packet packet);
    case (packet.message)
      SidebandMsgLinkMgmtAdapter0ReqActive: check_active_request(packet);
      SidebandMsgLinkMgmtAdapter0RspActive:
        if (!packet.is_stall()) check_active_answer(packet);
      SidebandMsgLinkMgmtAdapter0ReqLinkReset: check_exit_request(
          packet, StatusLinkReset);
      SidebandMsgLinkMgmtAdapter0ReqDisable: check_exit_request(
          packet, StatusDisabled);
      SidebandMsgLinkMgmtAdapter0RspL1, SidebandMsgLinkMgmtAdapter0RspL2,
      SidebandMsgLinkMgmtAdapter0RspPmnak: check_pm_answer(packet);
      SidebandMsgLinkMgmtAdapter0ReqL1, SidebandMsgLinkMgmtAdapter0ReqL2:
        if (!link.was_lost(packet))
          waits[packet.message] = new(packet.start_time);
      SidebandMsgParityFeatureAck, SidebandMsgParityFeatureNak: begin
        `AGENT_CHECK_RULE(AdapterMessageParityFeatureRefused,
                    packet.message == SidebandMsgParityFeatureNak,
                    ("expected {ParityFeature.Nak} in Raw Format, actual %s",
                     packet.convert2string()))
        parity_is_open = 0;
      end
      default:
        if (packet.message != SidebandMsgUndefined)
          `AGENT_CHECK_RULE(AdapterMessageNoErrorMessage, !(packet.message inside {
                          SidebandMsgErrMsgCorrectable, SidebandMsgErrMsgNonFatal,
                          SidebandMsgErrMsgFatal}),
                      ("expected no {ErrMsg}, actual %s",
                       packet.convert2string()))
    endcase
  endfunction

  local function bit held_just_before(timed_condition condition,
                                      realtime moment);
    return condition.held_between(moment - cfg.crossing_time(), moment);
  endfunction

  local function void check_active_request(sideband_packet packet);
    realtime moment = packet.start_time;
    bit was_due = may_request.held_between(link.rdi_left_active, moment);
    `AGENT_CHECK_RULE(AdapterMessageActiveRequestAfterRdi,
                was_due || held_just_before(link.rdi_active, moment),
                ("expected RDI in Active before Req.Active, actual %s",
                 status_name(link.rdi)))
    `AGENT_CHECK_RULE(AdapterMessageActiveRequestAfterPresence,
                was_due || held_just_before(is_present, moment),
                ("expected pl_inband_pres 1 before Req.Active, actual 0"))
    `AGENT_CHECK_RULE(AdapterMessageActiveRequestHasCause,
                was_due || held_just_before(is_asked, moment),
                ("expected RequestActive after NOP before Req.Active, %s",
                 {"actual ", request_name(link.fdi_request)}))
    if (link.was_lost(packet)) return;
    `AGENT_CHECK_RULE(AdapterMessageActiveRequestOnce, !request_sent,
                ("expected one Req.Active for each way into Active, actual %s",
                 "another"))
    request_sent = is_of_this_entry(moment);
    active_is_old = !request_sent;
    waits[packet.message] = new(moment);
    wait_for_request = new(moment);
    note_conditions();
  endfunction

  // RDI was in Active when the message began. A message that began in the
  // Retrain belongs to the previous entry, even if a narrow bus still carries
  // it after RDI has returned to Active
  local function bit is_of_this_entry(realtime moment);
    return link.rdi_active.began_before(moment + cfg.clock_period);
  endfunction

  local function void check_active_answer(sideband_packet packet);
    realtime moment = packet.start_time;
    bit was_due = may_answer.held_between(link.rdi_left_active, moment);
    `AGENT_CHECK_RULE(AdapterMessageActiveResponseAfterRdi,
                was_due || held_just_before(link.rdi_active, moment),
                ("expected RDI in Active before Rsp.Active, actual %s",
                 status_name(link.rdi)))

    // Retrain closes the receiver, so an answer that waited through it
    // reports an open receiver to the remote although it is closed
    `AGENT_CHECK_RULE(AdapterMessageActiveResponseAfterReceiver,
                held_just_before(receiver_is_open, moment),
                ("expected pl_rx_active_req and lp_rx_active_sts 1 at %s, %s",
                 "Rsp.Active", "actual 0"))
    if (link.was_lost(packet)) return;
    owes_answer = 0;

    // FDI may enter Active before the end of the message
    response_sent = is_of_this_entry(moment) ||
                    !is_active(link.fdi) && fdi_was_up_at < moment;
    note_conditions();
  endfunction

  local function void check_exit_request(sideband_packet packet,
                                         state_status_e target);
    blame_reset_bit(packet.convert2string());
    `AGENT_CHECK_RULE(AdapterMessageExitRequestHasCause,
                is_wanted.exists(target) && is_wanted[target],
                ("expected a cause for %s before it, actual %s",
                 target.name(), packet.convert2string()))

    // Request that is still being received as RDI goes down gets no answer
    if (!link.was_lost(packet))
      waits[packet.message] = new(packet.start_time);
    note_conditions();
  endfunction

  // Outside Active the answer may be sent at once
  local function void check_pm_answer(sideband_packet packet);
    `AGENT_CHECK_RULE(AdapterMessagePmRequestRefused,
                packet.message == SidebandMsgLinkMgmtAdapter0RspPmnak,
                ("expected Rsp.PMNAK, as this die never sleeps, actual %s",
                 packet.convert2string()))
    if (!pm_is_open || packet.message != SidebandMsgLinkMgmtAdapter0RspPmnak) return;
    if (!pm_left_active)
      `AGENT_CHECK_RULE(AdapterMessagePmRefusalNotEarly,
                  pm_timer.elapsed(packet.start_time) + cfg.clock_period >=
                  cfg.pm_watch_time,
                  ("expected at least %0t in Active before it, actual %0t",
                   cfg.pm_watch_time, pm_timer.elapsed(packet.start_time)))
    check_pm_time(packet.start_time);
    check_pm_in_retrain(packet.start_time);
    if (is_excused(time_able_to_answer(packet.start_time))) note_known_limit();
    pm_is_open = 0;
  endfunction

  // "If the Adapter LSM receives a PM Request sideband message after it has
  // transitioned to Retrain, it must immediately respond"
  local function void check_pm_in_retrain(realtime moment);
    realtime waited = time_able_to_answer(moment);
    if (is_excused(waited)) return;
    if (pm_met_retrain)
      `AGENT_CHECK_RULE(AdapterMessagePmRefusedAtOnceInRetrain,
                  waited <= cfg.at_once_clocks * cfg.clock_period +
                            cfg.narrow_bus_time(),
                  ("expected Rsp.PMNAK at once in Retrain, actual after %0t",
                   waited))
  endfunction

  // Refusal still has to come within the 2 us that apply in Active
  local function bit is_excused(realtime waited);
    return cfg.excuses_late_refusal && pm_met_last_clock &&
           waited > cfg.at_once_clocks * cfg.clock_period +
                    cfg.narrow_bus_time() &&
           waited <= 2 * cfg.pm_watch_time + cfg.clock_period;
  endfunction

  // Refusal needs a credit of the PHY, which returns a credit only "once
  // the corresponding transaction has been processed or deallocated". The time
  // without a credit isn't the Adapter's.
  local function realtime time_able_to_answer(realtime moment);
    realtime waited = moment - pm_came_at;
    realtime with_credit =
        (rdi_link.clocks_with_credit - pm_credit_clocks) * cfg.clock_period -
        ($realtime - moment);
    return with_credit < waited ? with_credit : waited;
  endfunction

  local function void note_known_limit();
    `uvm_info("known_limit", "late_refusal_after_retrain", UVM_NONE)
    situation_log::note("late_refusal_after_retrain");
  endfunction

  local function void check_pm_time(realtime moment);
    `AGENT_CHECK_RULE(AdapterMessagePmRefusalInTime,
                pm_timer.elapsed(moment) <=
                cfg.pm_answer_limit + cfg.clock_period,
                ("expected Rsp.PMNAK within %0t in Active, actual %0t",
                 cfg.pm_answer_limit, pm_timer.elapsed(moment)))
  endfunction

  // "Permitted to disable PM flows by always sending a PMNAK"
  local function void check_sleep(string bus, bit is_awake, string text);
    `AGENT_CHECK_RULE(AdapterMessagePmStateNeverEntered, is_awake,
                ("expected neither L1 nor L2 on %s, actual %s", bus, text))
  endfunction

  // Retrain doesn't cancel it, as LinkReset and Disabled are entered from
  // Retrain too
  local function void note_agreed_exit(sideband_packet packet);
    if (!(packet.message inside {SidebandMsgLinkMgmtAdapter0RspLinkReset,
                                 SidebandMsgLinkMgmtAdapter0RspDisable}) ||
        packet.is_stall() || link.was_lost(packet)) return;
    is_going_down = !is_link_down(link.rdi);
    if (packet.direction == SidebandDirectionToRemote) exit_answered_at = $realtime;
    if (exit_first_agreed_at == adapter_env_config::NEVER ||
        exit_first_agreed_at < link.link_since)
      exit_first_agreed_at = $realtime;
    end_active_waits();
    note_conditions();
    if (!is_still_up()) return;
    if (!exit_is_agreed()) begin
      exit_agreed_at = $realtime;
      exit_was_granted = 0;
    end
    exit_was_granted |= packet.direction == SidebandDirectionFromRemote;
  endfunction

  function bit exit_is_agreed();
    return exit_agreed_at != adapter_env_config::NEVER;
  endfunction

  function bit no_exit_agreed_before(realtime moment);
    return exit_first_agreed_at != adapter_env_config::NEVER &&
           exit_first_agreed_at >= moment;
  endfunction

  // Remote has requested an exit, and our answer hasn't left yet
  function bit owes_answer_to_exit();
    return owes_exit_answer.size() != 0;
  endfunction

  // Remote has granted an exit, and the Adapter leaves "upon receiving the
  // sideband message response". After an answer of its own it first gives the
  // PHY time to stall RDI
  function bit exit_is_due();
    return exit_is_agreed() && exit_was_granted;
  endfunction

  // Adapter has requested an exit, and the remote hasn't answered yet
  function bit awaits_exit_answer();
    return waits.exists(SidebandMsgLinkMgmtAdapter0ReqLinkReset) ||
           waits.exists(SidebandMsgLinkMgmtAdapter0ReqDisable);
  endfunction

  local function bit is_still_up();
    return is_active(link.fdi) || link.fdi == StatusRetrain;
  endfunction

  // Conditions for Active were met before the exit was agreed on, so FDI
  // may pass through it
  local function bit rises_before_exit();
    return link.fdi == StatusActive &&
           is_handshake_done.began_before(exit_agreed_at +
                                          cfg.clock_period / 2);
  endfunction

  local function void check_agreed_exit(realtime wait_time);
    if (exit_agreed_at == adapter_env_config::NEVER) return;
    `AGENT_CHECK_RULE(AdapterMessageAgreedExitTaken,
                !is_still_up() || $realtime - exit_agreed_at <= wait_time,
                ("expected FDI to go where the dies agreed %0t ago, actual %s",
                 $realtime - exit_agreed_at, status_name(link.fdi)))
  endfunction

  local function void note_exit_message(sideband_packet packet,
                                        state_status_e target);
    is_negotiated[target] = 1;
    if (packet.message inside {SidebandMsgLinkMgmtAdapter0ReqLinkReset,
                               SidebandMsgLinkMgmtAdapter0ReqDisable} &&
        !link.was_lost(packet)) owes_exit_answer[target] = 1;
  endfunction

  local function void note_exit_answer(sideband_packet packet);
    state_status_e target;
    case (packet.message)
      SidebandMsgLinkMgmtAdapter0RspLinkReset: target = StatusLinkReset;
      SidebandMsgLinkMgmtAdapter0RspDisable:   target = StatusDisabled;
      default:                                 return;
    endcase
    if (packet.is_stall()) return;
    owes_exit_answer.delete(target);
    if (!link.was_lost(packet)) owe_answered_exit(target, packet.start_time);
  endfunction

  // FDI may have left that state just as the answer left, and then the Adapter
  // may handle it either way
  local function void owe_answered_exit(state_status_e target,
                                        realtime answer_began);
    bit is_above = link.fdi == StatusReset ||
                   link.fdi == StatusLinkReset && target == StatusDisabled;
    if (!is_above || $realtime - link.fdi_since <= cfg.crossing_time()) return;
    if (has_exit_to_follow && answered_exit == StatusDisabled) return;
    has_exit_to_follow = 1;
    exit_answer_began = answer_began;
    answered_exit = target;
  endfunction

  // FDI follows RDI once RDI is down
  local function void settle_answered_exit();
    if (link.fdi inside {answered_exit, StatusDisabled, StatusLinkError,
                         StatusActive} || is_link_down(link.rdi))
      has_exit_to_follow = 0;
  endfunction

  function bit owes_answered_exit();
    return has_exit_to_follow;
  endfunction

  // Called once for each exit and for the Active messages that were in flight
  // as our answer left. From here on it is an exit from Active like any other
  local function void judge_pass();
    if (!has_exit_to_follow && !has_passed_active) return;
    `AGENT_CHECK_RULE(AdapterMessageOnePassThroughActive,
                !has_passed_active &&
                was_sent_before_exit(SidebandMsgLinkMgmtAdapter0ReqActive) &&
                was_sent_before_exit(SidebandMsgLinkMgmtAdapter0RspActive),
                ("expected no more than one pass to %s, %s, actual %0d before",
                 answered_exit.name(), "with no new message for Active",
                 has_passed_active))
    if (has_passed_active) return;
    situation_log::note("active_passed_on_way_down");
    has_passed_active = 1;

    // Limit for the exit restarts here. Together with the limit for the
    // entry it is used twice, which is correct as there is at most one pass
    // through Active
    exit_agreed_at = $realtime;
    exit_was_granted = 0;
  endfunction

  local function bit was_sent_before_exit(sideband_msg_e message);
    return active_sent_at.exists(message) &&
           active_sent_at[message] < exit_answer_began;
  endfunction

  function bit is_passing_active();
    return has_passed_active;
  endfunction

  // Reset ends earlier requests, but not a request that arrived while FDI was
  // still in the exit of the last link and that waits for its answer
  local function void settle_negotiated();
    state_status_e settled[$];
    foreach (is_negotiated[target])
      if (!owes_exit_answer.exists(target)) settled.push_back(target);
    foreach (settled[i]) is_negotiated.delete(settled[i]);
  endfunction

  // Request of the remote on an old link ends with it, unless RDI entered
  // that state and FDI has yet to follow
  local function void forget_old_requests();
    state_status_e old[$];
    foreach (is_negotiated[target])
      if (!was_on_rdi.exists(target)) old.push_back(target);
    foreach (old[i]) is_negotiated.delete(old[i]);
    owes_exit_answer.delete();
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (link.rdi == StatusReset && link.fdi == StatusReset &&
        link.has_link && link.link_since == $realtime) forget_old_requests();
    if (item.kind == LayerEventLinkErrorRaised) begin
      drop_reset_watch();
      check_waits();
      has_given_up = !is_link_down(link.rdi);
    end
    if (item.kind == LayerEventRequestChanged &&
        item.now.lp_state_req != RequestActive)
      blame_reset_bit({request_name(item.now.lp_state_req), " on RDI"});
    if (item.kind == LayerEventRequestChanged)
      check_sleep("RDI", !(item.now.lp_state_req inside {RequestL1,
                                                         RequestL2}),
                  request_name(item.now.lp_state_req));
  endfunction

  // Time of an Active request belongs to the Active entry of FDI, which is
  // abandoned once both dies agree on an exit. RDI may stay in Active for a
  // whole timeout after that. The request may have timed out in the clocks
  // before. It still counts as open for the checker of the link
  local function void end_active_waits();
    sideband_msg_e request = SidebandMsgLinkMgmtAdapter0ReqActive;
    if (waits.exists(request)) begin
      check_wait(request, waits[request]);
      answered_waits[request] = waits[request];
      answered_at[request] = $realtime;
      waits.delete(request);
    end
    end_given_up(request);
    remote_request_given_up = 0;
    remote_request_reopened = 0;
    if (!waits_for_remote || remote_asked) return;
    check_wait(request, wait_for_request);
    remote_asked = 1;
    remote_asked_at = $realtime;
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    state_status_e target = state_status_e'(link.fdi);
    if (is_active(from)) fdi_was_up_at = $realtime;
    if (from inside {StatusLinkReset, StatusDisabled, StatusLinkError})
      has_passed_active = 0;
    if (link.fdi == StatusActive && from != StatusActive) judge_pass();
    settle_answered_exit();
    if (is_link_down(link.fdi)) is_going_down = 0;
    if (is_active(link.fdi) && !is_active(link.rdi)) response_sent = 0;
    check_sleep("FDI", !(target inside {StatusL1, StatusL2}),
                target.name());
    if (!is_active(link.fdi))
      blame_reset_bit({"FDI in ", status_name(link.fdi)});

    // Without a link no request on the pins would show it
    if (link.fdi == StatusLinkReset && had_reset_bit())
      `AGENT_CHECK_RULE(AdapterMessageResetBitHasNoEffect,
                  is_wanted.exists(StatusLinkReset) ||
                  is_negotiated.exists(StatusLinkReset),
                  ("expected a request for LinkReset beside ucieLinkReset, %s",
                   "actual none"))
    if (!is_active(from) || !is_still_up())
      check_agreed_exit(rises_before_exit() ? cfg.reaction_time()
                                            : cfg.crossing_time());
    if (!is_still_up()) exit_agreed_at = adapter_env_config::NEVER;
    pm_timer.set_running(is_active(link.fdi));
    if (pm_met_retrain && $realtime - pm_came_at <= cfg.crossing_time())
      pm_met_retrain = 0;
    if (pm_is_open && pm_met_retrain && from == StatusRetrain &&
        link.fdi == StatusActive &&
        $realtime - pm_came_at <= cfg.crossing_time() + cfg.clock_period)
      pm_met_last_clock = 1;
    if (!is_active(link.fdi)) pm_left_active = 1;
    if (link.fdi == StatusActive && !is_active(from))
      `AGENT_CHECK_RULE(AdapterMessageActiveAfterHandshake,
                  was_lately(is_handshake_done),
                  ("expected Rsp.Active sent and received, actual 0b%0b 0b%0b",
                   response_sent, response_received))

    // "If the RDI state is already in a Link down state and the Link is not
    // currently training, then there is no need to notify the remote"
    note_conditions();
    if (target inside {StatusLinkReset, StatusDisabled} &&
        !was_lately(link.remote_is_gone) && !link.was_on_old_link) begin
      bit is_agreed = is_negotiated.exists(target) && is_negotiated[target];

      // RDI entered that state while FDI was held in LinkError
      if (link.shows_missed_exit) exits_excused += !is_agreed;
      else
        `AGENT_CHECK_RULE(AdapterMessageExitNegotiated, is_agreed,
                    ("expected the remote to request %s or agree, %s",
                     target.name(), "actual neither"))
    end
    if (is_link_down(link.fdi)) end_active_waits();
    if (is_active(link.fdi) && is_active(from)) return;
    if (is_active(from)) begin
      response_sent = 0;
      response_received = 0;
    end
    if (link.fdi == StatusReset) begin
      settle_negotiated();
      was_on_rdi.delete();
      is_wanted.delete();
    end
    start_state();
  endfunction

  protected virtual function void check_end();
    sideband_msg_e left_over[$];
    end_reset_watch();
    if (!is_active(link.rdi)) return;
    check_agreed_exit(cfg.reaction_time());
    check_waits();
    foreach (unsent[request]) left_over.push_back(request);
    note_open_together(0, unsent.size());
    foreach (left_over[i]) note_unsent(left_over[i], 0);
    `AGENT_CHECK_RULE(AdapterMessageParityFeatureAnswered, !parity_is_open,
                ("expected {ParityFeature.Nak}, actual no answer"))
  endfunction
endclass
