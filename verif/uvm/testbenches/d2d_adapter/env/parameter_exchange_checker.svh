typedef enum int {
  ParameterExchangeAfterRdiActive,
  ParameterExchangeOneAdvertisement,
  ParameterExchangeAdvertisementCorrect,
  ParameterExchangeOnlyAdvertisements,
  ParameterExchangePresenceAfterExchange,
  ParameterExchangePassReportHasCause,
  ParameterExchangePassReportGiven,
  ParameterExchangePassReportOfThisLink,
  ParameterExchangeInvalidReportHasCause,
  ParameterExchangeFailureReportedOnce,
  ParameterExchangeTimeoutHasCause,
  ParameterExchangeTimeoutNotEarly,
  ParameterExchangeEndsInTime,
  ParameterExchangeTimeoutEndsInLinkError,
  ParameterExchangeFailureTakesLinkDown
} parameter_exchange_rule_e;

// Checks the exchange of capabilities between the two Adapters before FDI
// enters Active
class parameter_exchange_checker extends
    adapter_checker #(parameter_exchange_rule_e);
  `uvm_component_utils(parameter_exchange_checker)

  // Set since RDI last left a state in which the link is down
  local bit is_up;
  local bit was_sent;
  local bit was_heard;
  local adapter_capabilities_s sent;
  local adapter_capabilities_s heard;
  local bit failure_reported;

  // After a timeout of the exchange, a longer timeout allows a second report
  local bit has_timed_out;
  local bit is_reopened;

  // Error that has to take RDI down, or to LinkError if it was a timeout
  local bit owes_link_down;
  local bit owes_linkerror;

  // PHY may have decided on a change of RDI before lp_linkerror reached it.
  // One such change is allowed for each error, and LinkError is still required
  // afterwards
  local realtime error_reported_at;
  local bit has_passed_over;
  int unsigned changes_passed_over;
  local int unsigned errors_reported;
  local realtime request_changed_at;
  local realtime linkerror_raised_at;

  // Conditions that other checkers may observe a moment late
  local timed_condition owes_advertisement;
  local timed_condition agreed;

  // RDI is up for a new link, and the two Adapters haven't agreed yet
  local timed_condition awaits_agreement;
  local int unsigned links;

  // FDI has left since the agreement on this link, from Active or from Reset.
  // This ends the agreement
  local bit fdi_has_left;

  // FDI left Reset for a lower state before the two Adapters had agreed. The
  // exchange is a step on the way to "bring FDI state machine to Active", and
  // this entry was abandoned, so a later message completes nothing until the
  // next link
  local bit was_given_up;
  int unsigned exchanges_given_up;

  // Registers had to show the success of this link's exchange by now, or
  // have shown it
  local bit success_was_due;

  // RDI left for Retrain before that, so the success may show after the Retrain
  local bit success_was_cut_off;
  local realtime rdi_active_since;
  local int unsigned successes_cut_off;
  local int unsigned links_under_old_fdi;

  // Values that the registers show
  local bit has_raw_format;
  local bit raw_format_setting;
  local bit is_passed;
  local realtime passed_until;

  // Only runs while RDI is in Active, and until both dies agree on an exit
  local state_timer timer;
  local realtime exit_agreed_at = adapter_env_config::NEVER;

  // Set by our own answer, which the Adapter knows of before the answer has
  // left
  local bit exit_was_answered;

  // Time from the exit request of the Adapter on RDI until the PHY follows. The
  // end of the exchange depends on the PHY then
  local state_timer standstill;
  local int unsigned standstills;
  local logic [3:0] rdi_request;
  local bit asks_linkerror;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    timer = new();
    standstill = new();
    owes_advertisement = timed_condition::type_id::create("owes_advertisement");
    agreed = timed_condition::type_id::create("agreed");
    awaits_agreement = timed_condition::type_id::create("awaits_agreement");
  endfunction

  virtual function string rule_name(parameter_exchange_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    is_up = 0;
    was_given_up = 0;
    owes_advertisement.restart();
    agreed.restart();
    awaits_agreement.restart();
    owes_link_down = 0;
    owes_linkerror = 0;
    timer.set_running(0);
    standstill.set_running(0);
    rdi_request = RequestNop;
    asks_linkerror = 0;
    forget_exchange();
  endfunction

  local function void forget_exchange();
    was_sent = 0;
    has_raw_format = raw_format_setting;
    was_heard = 0;
    exit_agreed_at = adapter_env_config::NEVER;
    exit_was_answered = 0;
    failure_reported = 0;
    has_timed_out = 0;
    is_reopened = 0;
    restart_timers();
    note_progress();
  endfunction

  local function bit exit_is_agreed();
    return exit_agreed_at != adapter_env_config::NEVER;
  endfunction

  // Timer has been stopped since the dies agreed on the exit, and RDI is
  // still up
  local function realtime time_since_agreement();
    return exit_is_agreed() ? $realtime - exit_agreed_at : 0;
  endfunction

  local function void restart_timers();
    timer.restart();
    standstill.restart();
  endfunction

  // State before this event counts, so a withdrawn request doesn't extend
  // the time
  virtual function void note_rdi_event(layer_event item);
    if (!(item.kind inside {LayerEventRequestChanged, LayerEventLinkErrorRaised})) return;
    if (item.kind == LayerEventRequestChanged) request_changed_at = $realtime;
    else linkerror_raised_at = $realtime;
    rdi_request = item.now.lp_state_req;
    asks_linkerror = item.now.lp_linkerror;
    follow_standstill();
  endfunction

  local function void follow_standstill();
    bit is_asked = is_active(link.rdi) &&
                   (asks_linkerror ||
                    rdi_request inside {RequestLinkReset, RequestDisabled});
    if (is_asked && !standstill.is_on() && is_up && !is_agreed()) begin
      check_exchange_time();
      standstills++;
    end
    standstill.set_running(is_asked);
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("rule_excused", $sformatf(
        "%s excused %0d", rule_id(ParameterExchangeTimeoutEndsInLinkError),
        changes_passed_over), UVM_LOW)
    if (standstills != 0)
      `uvm_info("exchange_stood_still", $sformatf("%0d times", standstills),
                UVM_LOW)
    if (exchanges_given_up != 0)
      `uvm_info("exchange_given_up", $sformatf("%0d times",
                                               exchanges_given_up), UVM_LOW)
    if (successes_cut_off != 0)
      `uvm_info("success_cut_off", $sformatf("%0d times", successes_cut_off),
                UVM_LOW)
    if (links_under_old_fdi != 0)
      `uvm_info("new_link_under_old_fdi",
                $sformatf("%0d times", links_under_old_fdi), UVM_LOW)
  endfunction

  local function bit is_agreed();
    return was_sent && was_heard && agree_on_raw_streaming(sent, heard);
  endfunction

  // Both have sent their capabilities, and these don't match
  function bit has_failed();
    return was_sent && was_heard && !is_agreed();
  endfunction

  // RDI shows LinkError one clock after the Adapter has given up
  function bit is_overdue();
    realtime crossing = cfg.crossing_time() + cfg.clock_period;
    return is_up && !agreed.began_before($realtime - crossing) &&
           timer.given_up_after(crossing) >=
           cfg.earliest(cfg.exchange_timeout);
  endfunction

  local function void note_progress();
    owes_advertisement.set(is_up && !was_sent);
    if (is_agreed() && !agreed.holds()) begin
      fdi_has_left = 0;
      exchanges_given_up += was_given_up;
    end
    if (!is_agreed()) begin
      success_was_due = 0;
      success_was_cut_off = 0;
    end
    agreed.set(is_agreed());
    awaits_agreement.set(is_up && !is_agreed());
  endfunction

  // From the second of the two advertisements until either interface goes down
  function bit agreed_since(realtime moment);
    return is_up && !fdi_has_left && !was_given_up &&
           agreed.began_before(moment);
  endfunction

  function bit completed_nothing();
    return is_up && was_given_up && agreed.holds();
  endfunction

  // Hardware sets the bit "after successful Parameter exchange", without a time
  // in the spec. The exchange belongs to a stage that begins with RDI in
  // Active, and its timer "only increments while RDI is in Active state". So
  // the time stops in a Retrain, and a success that didn't show before may show
  // once RDI is in Active again. Once it has shown it stays
  function bit owes_success(realtime moment);
    if (!agreed_since(moment)) return 0;
    return success_was_due ||
           is_active(link.rdi) && rdi_active_since < moment;
  endfunction

  function void note_success_shown();
    if (agreed.holds()) success_was_due = 1;
  endfunction

  function bit had_success_cut_off();
    return success_was_cut_off;
  endfunction

  local function void follow_success(logic [3:0] from);
    realtime since = $realtime - cfg.reaction_time();
    if (is_active(link.rdi) && !is_active(from)) rdi_active_since = $realtime;
    if (is_active(link.rdi) || !is_active(from)) return;
    if (agreed_since(since) && rdi_active_since < since) success_was_due = 1;
    if (link.rdi != StatusRetrain || !agreed.holds() || success_was_due)
      return;
    success_was_cut_off = 1;
    successes_cut_off++;
  endfunction

  function bit is_past_latest();
    return awaits_agreement.holds() && !exit_is_agreed() &&
           timer.elapsed() - standstill.elapsed() >
           cfg.latest(cfg.exchange_timeout);
  endfunction

  function bit awaited_agreement_since(realtime moment);
    return awaits_agreement.began_before(moment);
  endfunction

  // "Hardware updates this bit to 1b after successful Parameter exchange", and
  // "on every link training", so before that it must not show the success of
  // the last link. Another rule checks a bit that rises too early
  local task check_old_report();
    int unsigned this_link = links;
    realtime up_since = $realtime;
    #(cfg.crossing_time());
    if (links != this_link || !awaits_agreement.holds()) return;
    `AGENT_CHECK_RULE(ParameterExchangePassReportOfThisLink, !is_passed,
                ("expected no success before the new exchange, %s",
                 $sformatf("actual 1, RDI up since %0t, FDI in %s", up_since,
                           status_name(link.fdi))))
  endtask

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    timer.set_running(is_active(link.rdi) && !exit_is_agreed());
    follow_success(from);
    check_way_of_error(item);
    if (!is_up && is_active(link.rdi)) begin
      is_up = 1;
      links++;
      was_given_up = 0;
      links_under_old_fdi += is_active(link.fdi);
      note_progress();
      if (cfg.has_report_pins)
        fork
          check_old_report();
        join_none
    end else if (is_up && is_link_down(link.rdi)) begin
      if (!is_agreed() && !standstill.is_on()) check_exchange_time();
      is_up = 0;

      // Next link starts with a new request
      asks_linkerror = 0;
      forget_exchange();
    end
    follow_standstill();
  endfunction

  local function void check_way_of_error(layer_event item);
    bit is_as_owed = (!owes_link_down || is_link_down(link.rdi)) &&
                     (!owes_linkerror || link.rdi == StatusLinkError);
    if (!is_as_owed && precedes_linkerror(item)) begin
      has_passed_over = 1;
      changes_passed_over++;
      fork
        check_linkerror_follows();
      join_none
      return;
    end
    if (owes_link_down)
      `AGENT_CHECK_RULE(ParameterExchangeFailureTakesLinkDown, is_link_down(link.rdi),
                  ("expected RDI to go down after a failed exchange, actual %s",
                   status_name(link.rdi)))
    if (owes_linkerror)
      `AGENT_CHECK_RULE(ParameterExchangeTimeoutEndsInLinkError, link.rdi == StatusLinkError,
                  ("expected RDI to go to LinkError after a timeout, actual %s",
                   status_name(link.rdi)))
    owes_link_down = 0;
    owes_linkerror = 0;
  endfunction

  // Spec has no time from an error to lp_linkerror, so the limit is ours. A
  // state that the Adapter requested only after the error is no earlier
  // decision
  local function bit precedes_linkerror(layer_event item);
    bit was_asked_for = item.past.lp_state_req == link.rdi &&
                        request_changed_at >= error_reported_at;
    return !has_passed_over && item.past.lp_linkerror === 0 &&
           !was_asked_for &&
           $realtime - error_reported_at <= cfg.reaction_time();
  endfunction

  local function bit asks_for_link_down();
    return rdi_request inside {RequestLinkReset, RequestDisabled};
  endfunction

  // RDI may stay in its new state, so its next change alone isn't a sufficient
  // check
  local task check_linkerror_follows();
    int unsigned this_error = errors_reported;
    realtime passed_at = $realtime;
    #(cfg.reaction_time());
    if (errors_reported != this_error || linkerror_raised_at >= passed_at)
      return;
    if (owes_linkerror)
      `AGENT_CHECK_RULE(ParameterExchangeTimeoutEndsInLinkError, 0,
                  ("expected lp_linkerror after a timeout, actual RDI in %s",
                   status_name(link.rdi)))
    if (owes_link_down && !asks_for_link_down())
      `AGENT_CHECK_RULE(ParameterExchangeFailureTakesLinkDown, 0,
                  ("expected a way down after a failed exchange, actual %s",
                   {"RDI in ", status_name(link.rdi)}))
    owes_linkerror = 0;
    owes_link_down &= asks_for_link_down();
  endtask

  local function void note_error();
    errors_reported++;
    error_reported_at = $realtime;
    has_passed_over = 0;
  endfunction

  // Either both agreed in time, or the Adapter gave up in time
  local function void check_exchange_time();
    realtime elapsed = timer.elapsed() - standstill.elapsed();
    `AGENT_CHECK_RULE(ParameterExchangeEndsInTime,
                elapsed <= cfg.latest(cfg.exchange_timeout),
                ("expected the exchange to end within %0t in Active, %s",
                 cfg.latest(cfg.exchange_timeout),
                 $sformatf("actual %0t", elapsed)))
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (packet.message inside {SidebandMsgLinkMgmtAdapter0RspLinkReset,
                               SidebandMsgLinkMgmtAdapter0RspDisable} &&
        !packet.is_stall() && !link.was_lost(packet)) begin
      exit_was_answered |= is_up && packet.direction == SidebandDirectionToRemote;
      if (!exit_is_agreed()) note_agreed_exit();
    end
    if (packet.direction == SidebandDirectionToRemote) check_sent(packet);
    else if (packet.message == SidebandMsgAdvCapAdapter) hear(packet);
    else if (is_exchange_message(packet.message) && packet.is_stall())
      restart_timers();
  endfunction

  // Exchange isn't needed any more
  local function void note_agreed_exit();
    if (!is_up) return;
    if (!is_agreed() && !standstill.is_on()) check_exchange_time();
    exit_agreed_at = $realtime;
    timer.set_running(0);
  endfunction

  local function bit is_exchange_message(sideband_msg_e message);
    return message inside {SidebandMsgAdvCapAdapter, SidebandMsgFinCapAdapter, SidebandMsgAdvCapCxl,
                           SidebandMsgFinCapCxl, SidebandMsgMultiProtAdvCapAdapter,
                           SidebandMsgMultiProtFinCapAdapter};
  endfunction

  local function void hear(sideband_packet packet);
    if (packet.is_stall()) begin
      restart_timers();
      return;
    end
    if (link.was_lost(packet)) return;
    if (!was_heard) heard = packet.data;
    was_heard = 1;
    note_progress();
    if (is_agreed()) check_exchange_time();
  endfunction

  local function void check_sent(sideband_packet packet);
    if (!is_exchange_message(packet.message)) return;
    `AGENT_CHECK_RULE(ParameterExchangeOnlyAdvertisements,
                      packet.message == SidebandMsgAdvCapAdapter &&
                !packet.is_stall(),
                ("expected only {AdvCap.Adapter} for Streaming, actual %s",
                 packet.convert2string()))
    if (packet.message != SidebandMsgAdvCapAdapter) return;
    `AGENT_CHECK_RULE(ParameterExchangeOneAdvertisement, !was_sent,
                ("expected one {AdvCap.Adapter} for each link, actual two"))
    `AGENT_CHECK_RULE(ParameterExchangeAfterRdiActive, was_sent ||
                owes_advertisement.held_between(link.rdi_left_active,
                                                packet.start_time),
                ("expected RDI in Active before {AdvCap.Adapter}, actual %s",
                 status_name(link.rdi)))
    if (link.was_lost(packet)) return;
    was_sent = 1;
    sent = packet.data;
    note_progress();
    check_capabilities(packet.data);
    if (is_agreed()) check_exchange_time();
  endfunction

  // Port type has no meaning here, and either die may set it
  local function void check_capabilities(adapter_capabilities_s actual);
    adapter_capabilities_s expected = own_capabilities();
    expected.downstream_port = actual.downstream_port;
    expected.upstream_port = actual.upstream_port;
    `AGENT_CHECK_RULE(ParameterExchangeAdvertisementCorrect, actual == expected,
                ("expected capabilities 0x%0h, actual 0x%0h", expected, actual))
  endfunction

  local function adapter_capabilities_s own_capabilities();
    adapter_capabilities_s own = raw_streaming_capabilities();
    own.raw_format = has_raw_format;
    return own;
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    if (is_passed && !item.reports.exchange_passed) passed_until = $realtime;
    is_passed = item.reports.exchange_passed;
    raw_format_setting = item.settings.raw_format_enable;
    if (item.is_time_extended()) is_reopened = has_timed_out;
    if (!was_sent) has_raw_format = raw_format_setting;
    if (item.is_exchange_passed())
      `AGENT_CHECK_RULE(ParameterExchangePassReportHasCause, was_lately(agreed),
                  ("expected success only after both agreed, actual %s",
                   describe_exchange()))
    if (item.is_exchange_invalid()) begin
      `AGENT_CHECK_RULE(ParameterExchangeInvalidReportHasCause, was_heard &&
                  !agree_on_raw_streaming(own_capabilities(), heard),
                  ("expected a failed exchange, actual %s",
                   describe_exchange()))
      note_failure();
      owes_link_down = 1;
      note_error();
    end
    if (!item.is_timeout() || !(item.reports.timeout_reason inside {
            AdapterTimeoutExchange, AdapterTimeoutResponse, AdapterTimeoutActiveEntry})) return;
    owes_linkerror = link.rdi != StatusLinkError;
    note_error();
    if (item.reports.timeout_reason != AdapterTimeoutExchange) return;
    `AGENT_CHECK_RULE(ParameterExchangeTimeoutHasCause,
                !agreed.began_before($realtime - cfg.crossing_time()),
                ("expected no timeout after both agreed, actual one"))
    `AGENT_CHECK_RULE(ParameterExchangeTimeoutHasCause, !exit_is_agreed() ||
                !exit_was_answered &&
                $realtime - exit_agreed_at <= cfg.crossing_time(),
                ("expected no timeout after the dies agreed to go down, %s",
                 $sformatf("actual %0t later", $realtime - exit_agreed_at)))
    `AGENT_CHECK_RULE(ParameterExchangeTimeoutNotEarly,
                timer.given_up_after(cfg.crossing_time()) +
                time_since_agreement() >= cfg.earliest(cfg.exchange_timeout),
                ("expected at least %0t in Active before it, actual %0t",
                 cfg.exchange_timeout,
                 timer.elapsed() + time_since_agreement()))
    if (is_reopened) situation_log::note("exchange_timeout_reported_again");
    else note_failure();
    has_timed_out = 1;
    is_reopened = 0;
  endfunction

  local function void note_failure();
    `AGENT_CHECK_RULE(ParameterExchangeFailureReportedOnce, !failure_reported,
                ("expected one report of a failed exchange, actual two"))
    failure_reported = 1;
  endfunction

  function string describe_exchange();
    return $sformatf("sent 0b%0b 0x%0h, received 0b%0b 0x%0h", was_sent, sent,
                     was_heard, heard);
  endfunction

  virtual function void note_fdi_event(layer_event item);
    if (item.kind == LayerEventPresenceChanged && item.now.pl_inband_pres)
      `AGENT_CHECK_RULE(ParameterExchangePresenceAfterExchange, was_lately(agreed),
                  ("expected both Adapters to agree before it, actual %s",
                   describe_exchange()))
  endfunction

  // Software reads the result, which has to be there once FDI enters Active
  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (is_link_down(link.fdi) && link.fdi != StatusReset) begin
      fdi_has_left = 1;
      if (is_up && from == StatusReset && !is_agreed()) was_given_up = 1;
    end
    if (cfg.has_report_pins && link.fdi == StatusActive &&
        from == StatusReset)

      // RDI may leave in the same clock, and the report falls with it
      `AGENT_CHECK_RULE(ParameterExchangePassReportGiven,
                  is_passed || passed_until == $realtime &&
                  link.rdi != StatusActive,
                  ("expected a successful exchange reported, actual none"))
  endfunction

  protected virtual function void check_end();
    if (is_up && !is_agreed()) check_exchange_time();
    if (owes_linkerror)
      `AGENT_CHECK_RULE(ParameterExchangeTimeoutEndsInLinkError, 0,
                  ("expected the timeout to take RDI to LinkError, actual %s",
                   status_name(link.rdi)))
    if (owes_link_down)
      `AGENT_CHECK_RULE(ParameterExchangeFailureTakesLinkDown, 0,
                  ("expected the error to take RDI down, actual %s",
                   status_name(link.rdi)))
  endfunction
endclass
