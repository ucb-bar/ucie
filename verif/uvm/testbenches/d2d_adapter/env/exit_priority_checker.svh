typedef enum int {
  ExitPriorityDisabledOverLinkReset,
  ExitPriorityDisabledFromLinkReset,
  ExitPriorityRemoteLinkResetFollowed,
  ExitPriorityRemoteDisabledFollowed,
  ExitPriorityNoAnswerWithoutLink,
  ExitPriorityExitHasNewCause
} exit_priority_rule_e;

typedef enum int {
  ExitRequesterProtocolLayer,
  ExitRequesterRemote
} exit_asker_e;

// If LinkReset and Disabled are both requested, FDI has to end in Disabled,
// whatever the source and the order of the requests. "The priority order from
// highest to lowest is LinkError, Disabled, LinkReset"
class exit_priority_checker extends adapter_checker #(exit_priority_rule_e);
  `uvm_component_utils(exit_priority_checker)

  // Sources of each request since FDI was last in Reset or Active, with the
  // time
  local realtime linkreset_asked[exit_asker_e];
  local realtime disabled_asked[exit_asker_e];

  // Time since when the Protocol Layer has requested Disabled in this
  // LinkReset. "The lower layer transitions to Disabled based on observing
  // lp_state_req == Disabled", so a sampled request counts even if it has been
  // withdrawn
  local realtime seen_in_linkreset;

  // Request of the remote is valid until FDI has reached that state or a
  // lower one. Neither the end of the link nor a failed training changes that,
  // as the remote itself has entered the state by then
  local realtime owed_since[state_status_e];
  local bit owed_link_is_over;

  // Set by a request for the state or by RDI entering it since FDI last entered
  // it. A visit that was requested once isn't shown again
  local bit has_cause[state_status_e];

  // Last time at which FDI left each state
  local realtime left_at[state_status_e];

  // Last time at which RDI entered LinkReset, Disabled or LinkError from
  // another state
  local realtime down_since;

  // Answers that the bus held back as RDI went down
  protected waiting_answer_tracker waiting;

  // For the coverage of the last pair
  local exit_asker_e linkreset_asker;
  local exit_asker_e disabled_asker;
  local bit disabled_was_first;

  covergroup both_asked;
    option.per_instance = 1;
    linkreset: coverpoint linkreset_asker;
    disabled: coverpoint disabled_asker;
    first: coverpoint disabled_was_first;
    pairs: cross linkreset, disabled;
    orders: cross linkreset, disabled, first {
      // Protocol Layer has one request at a time, and keeps its request for
      // Disabled
      ignore_bins one_request =
          binsof (linkreset) intersect {ExitRequesterProtocolLayer} &&
          binsof (disabled) intersect {ExitRequesterProtocolLayer} &&
          binsof (first) intersect {1};
    }
  endgroup

  covergroup late_answers;
    option.per_instance = 1;
    option.comment = "an answer that waited for the bus as RDI went down";
    fdi_before: coverpoint waiting.state_before {
      bins active = {StatusActive};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    waiting = waiting_answer_tracker::type_id::create("waiting");
    both_asked = new();
    late_answers = new();
  endfunction

  virtual function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    waiting.cfg = cfg;
    waiting.link = link;
  endfunction

  virtual function string rule_name(exit_priority_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    has_cause.delete();
    forget_requests();
    waiting.restart();
  endfunction

  local function void forget_requests();
    linkreset_asked.delete();
    disabled_asked.delete();
    seen_in_linkreset = adapter_env_config::NEVER;
    owed_since.delete();
    left_at.delete();
  endfunction

  // Request that arrives during the next training belongs to the next link
  virtual function void note_message(sideband_packet packet);
    waiting.note_packet(packet);
    judge_message(packet);
    waiting.note_judged(packet);
  endfunction

  local function void judge_message(sideband_packet packet);
    if (packet.is_stall()) return;
    if (packet.direction == SidebandDirectionToRemote) begin
      if (packet.message == SidebandMsgLinkMgmtAdapter0RspDisable) check_answer(packet);
      if (packet.message inside {SidebandMsgLinkMgmtAdapter0RspLinkReset,
                                 SidebandMsgLinkMgmtAdapter0RspDisable})
        settle_answered();
      return;
    end
    case (packet.message)
      SidebandMsgLinkMgmtAdapter0ReqLinkReset: owe(packet, StatusLinkReset);
      SidebandMsgLinkMgmtAdapter0ReqDisable:   owe(packet, StatusDisabled);
      default:                                 ;
    endcase
    if (packet.message == SidebandMsgLinkMgmtAdapter0ReqLinkReset)
      has_cause[StatusLinkReset] = 1;
    if (packet.message == SidebandMsgLinkMgmtAdapter0ReqDisable)
      has_cause[StatusDisabled] = 1;
    if (!is_active(link.rdi) || link.was_lost(packet)) return;
    case (packet.message)
      SidebandMsgLinkMgmtAdapter0ReqLinkReset: note(linkreset_asked, ExitRequesterRemote);
      SidebandMsgLinkMgmtAdapter0ReqDisable:   note(disabled_asked, ExitRequesterRemote);
      default:                                 ;
    endcase
  endfunction

  // With RDI down the request still counts, though no answer is possible. In
  // Reset without a training there is no link that it could belong to
  local function void owe(sideband_packet packet, state_status_e target);

    // Request from before RDI went down has ended with the link
    bit is_on_new_link = link.has_new_link() &&
                         (!is_down_state(link.rdi) ||
                          link.link_since >= down_since);
    if (link.rdi == StatusReset && !is_on_new_link) return;
    if (!is_link_down(link.rdi) && link.was_lost(packet)) return;
    if (owed_since.exists(target)) return;

    // On a link that is up or trains this is a new request, whatever states FDI
    // has visited
    if (is_down_state(link.rdi) && has_been_there(target)) return;
    if (link.has_nothing_to_follow(target)) return;
    owed_since[target] = $realtime;
    owed_link_is_over = is_link_down(link.rdi) && !is_on_new_link;
  endfunction

  // FDI has reached that state or a lower one
  local function bit has_been_there(state_status_e target);
    state_status_e deeper[$] = '{StatusDisabled, StatusLinkError};
    if (target == StatusLinkReset) deeper.push_back(StatusLinkReset);
    foreach (deeper[i]) if (was_in(deeper[i])) return 1;
    return 0;
  endfunction

  // Request that arrives with RDI down belongs to the link that ended, and
  // FDI may have gone down for that link and left again. FDI must have been
  // there with RDI in its present down state, as another down state starts
  // again
  local function bit was_in(state_status_e state);
    return link.fdi == state ||
           left_at.exists(state) && left_at[state] > down_since;
  endfunction

  // From LinkReset RDI may go further down, which counts as the same exit
  local function bit is_down_state(logic [3:0] status);
    return is_link_down(status) && status != StatusReset;
  endfunction

  // Link that is down has "no need to notify the remote Link partner", and
  // its sideband may be reset during the message
  local function void check_answer(sideband_packet packet);
    bit is_late = waiting.is_late(packet.start_time);
    bit has_waited = is_late && waiting.may_still_leave(packet.start_time);
    if (has_waited) begin
      late_answers.sample();
      situation_log::note("answer_waited_for_bus");
    end
    `AGENT_CHECK_RULE(ExitPriorityNoAnswerWithoutLink, !is_late || has_waited,
                ("expected no answer after RDI went down, actual %s",
                 packet.convert2string()))
  endfunction

  local function void note(ref realtime asked[exit_asker_e],
                           input exit_asker_e asker);
    if (!asked.exists(asker)) asked[asker] = $realtime;
  endfunction

  // In Active a request for Disabled can be withdrawn, and LinkReset may
  // already have started by then
  virtual function void note_fdi_event(layer_event item);
    waiting.note_fdi_event(item);
    if (item.kind != LayerEventRequestChanged) return;
    see_in_linkreset();
    if (link.fdi_request == RequestLinkReset) has_cause[StatusLinkReset] = 1;
    if (link.fdi_request == RequestDisabled) has_cause[StatusDisabled] = 1;
    if (link.fdi_request == RequestLinkReset)
      note(linkreset_asked, ExitRequesterProtocolLayer);
    if (link.fdi_request == RequestDisabled)
      note(disabled_asked, ExitRequesterProtocolLayer);
    else disabled_asked.delete(ExitRequesterProtocolLayer);
  endfunction

  local function void see_in_linkreset();
    if (link.fdi == StatusLinkReset && link.fdi_request == RequestDisabled &&
        seen_in_linkreset == adapter_env_config::NEVER)
      seen_in_linkreset = $realtime;
  endfunction

  // Priority between the two is only defined while the link is up. A
  // Disabled request of the remote still has to be followed
  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (is_down_state(link.rdi) && !is_down_state(from)) down_since = $realtime;

    // RDI following FDI into this state is no cause for another visit
    if (link.rdi inside {StatusLinkReset, StatusDisabled} &&
        link.fdi != link.rdi) has_cause[state_status_e'(link.rdi)] = 1;
    if (is_link_down(link.rdi) && !is_link_down(from)) waiting.note_rdi_down();
    if (!is_link_down(link.rdi) && is_link_down(from)) waiting.note_rdi_up();
    if (!is_link_down(link.rdi)) return;

    // Adapter may sample RDI before or after the change in this clock
    if (link.rdi == StatusReset && owed_link_is_over)
      forget_owed_since($realtime - cfg.clock_period);
    owed_link_is_over = 1;
    if (link.fdi inside {StatusLinkReset, StatusDisabled}) settle_owed();
    linkreset_asked.delete(ExitRequesterRemote);
    disabled_asked.delete(ExitRequesterRemote);
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (from == StatusLinkReset) judge_from_linkreset();
    judge_cause();
    see_in_linkreset();
    follow_owed(from);
    case (link.fdi)
      StatusDisabled:  judge(1);
      StatusLinkError: forget_requests();
      StatusReset:     judge(0);
      default:         ;
    endcase
  endfunction

  // "The lower layer transitions to the LinkReset state upon observing" a
  // request for it, or because the remote or RDI enters it. The same applies to
  // Disabled
  local function void judge_cause();
    state_status_e target = state_status_e'(link.fdi);
    if (!(target inside {StatusLinkReset, StatusDisabled})) return;
    `AGENT_CHECK_RULE(ExitPriorityExitHasNewCause, has_cause.exists(target),
                ("expected a new request for %s or RDI there, actual neither",
                 target.name()))
    has_cause.delete(target);
  endfunction

  // Request that is sampled only as FDI leaves is too late
  local function void judge_from_linkreset();
    if (seen_in_linkreset != adapter_env_config::NEVER &&
        link.fdi != StatusLinkError &&
        $realtime - seen_in_linkreset > cfg.crossing_time())
      `AGENT_CHECK_RULE(ExitPriorityDisabledFromLinkReset, link.fdi == StatusDisabled,
                  ("expected Disabled, requested in LinkReset %0t ago, %s",
                   $realtime - seen_in_linkreset,
                   {"actual ", status_name(link.fdi)}))
    seen_in_linkreset = adapter_env_config::NEVER;
  endfunction

  local function void forget_owed_since(realtime moment);
    state_status_e late[$];
    foreach (owed_since[target])
      if (owed_since[target] >= moment) late.push_back(target);
    foreach (late[i]) owed_since.delete(late[i]);
  endfunction

  // FDI that is still in that state as the answer leaves has followed the
  // request. It may leave at the same moment
  local function void settle_answered();
    if (link.fdi inside {StatusLinkReset, StatusDisabled}) settle_owed();
    else if (left_lately(StatusDisabled)) owed_since.delete();
    else if (left_lately(StatusLinkReset)) owed_since.delete(StatusLinkReset);
  endfunction

  local function bit left_lately(state_status_e target);
    return left_at.exists(target) &&
           $realtime - left_at[target] <= cfg.crossing_time();
  endfunction

  // Training that ends without a link takes the remote down as well. A remote
  // that has stayed down since the last link is already there
  virtual function void note_rdi_event(layer_event item);
    if (item.kind == LayerEventPresenceChanged)
      waiting.note_presence(item.now.pl_inband_pres);
    if (link.has_link || !is_link_down(link.rdi) || owed_since.size() == 0)
      return;
    owed_link_is_over = 1;
    if (link.fdi inside {StatusLinkReset, StatusDisabled}) settle_owed();
  endfunction

  // FDI may pass through Reset, and through Active on the link of the request,
  // but it can't begin a new link first
  local function void follow_owed(logic [3:0] from);
    if (from inside {StatusLinkReset, StatusDisabled, StatusLinkError})
      left_at[state_status_e'(from)] = $realtime;
    if (link.fdi inside {StatusLinkReset, StatusDisabled, StatusLinkError})
      settle_owed();
    if (link.fdi != StatusActive || is_active(from) || !owed_link_is_over)
      return;
    foreach (owed_since[target]) judge_owed(target, 0);
    owed_since.delete();
  endfunction

  // No agreement or answer is needed first, so FDI is about to move
  function bit has_to_follow_now();
    if (!is_link_down(link.rdi)) return 0;
    foreach (owed_since[target])
      if (link.fdi == StatusLinkReset && target == StatusDisabled ||
          link.fdi == StatusReset && owed_link_is_over) return 1;
    return 0;
  endfunction

  local function void settle_owed();
    if (link.fdi == StatusLinkError) owed_since.delete();
    if (owed_since.exists(StatusLinkReset))
      judge_owed(StatusLinkReset, 1);
    owed_since.delete(StatusLinkReset);
    if (link.fdi != StatusDisabled) return;
    if (owed_since.exists(StatusDisabled)) judge_owed(StatusDisabled, 1);
    owed_since.delete(StatusDisabled);
  endfunction

  local function void judge_owed(state_status_e target, bit is_followed);
    string text = $sformatf("expected %s, requested by the remote %0t ago, %s",
                            target.name(), $realtime - owed_since[target],
                            {"actual ", status_name(link.fdi)});
    if (target == StatusDisabled)
      `AGENT_CHECK_RULE(ExitPriorityRemoteDisabledFollowed, is_followed, ("%s", text))
    else
      `AGENT_CHECK_RULE(ExitPriorityRemoteLinkResetFollowed, is_followed, ("%s", text))
  endfunction

  // Request that arrives after FDI has started to move counts for the next
  // state
  local function void judge(bit is_disabled);
    if (linkreset_asked.size() != 0 && has_waited()) begin
      if (is_disabled) sample_pair();
      `AGENT_CHECK_RULE(ExitPriorityDisabledOverLinkReset, is_disabled,
                  ("expected FDI in Disabled after both requests, actual %s",
                   status_name(link.fdi)))
    end
    if (is_disabled || has_waited()) disabled_asked.delete();
    linkreset_asked.delete();
  endfunction

  local function bit has_waited();
    foreach (disabled_asked[asker])
      if ($realtime - disabled_asked[asker] > cfg.crossing_time()) return 1;
    return 0;
  endfunction

  local function void sample_pair();
    foreach (linkreset_asked[l]) foreach (disabled_asked[d]) begin
      linkreset_asker = l;
      disabled_asker = d;
      disabled_was_first = disabled_asked[d] < linkreset_asked[l];
      both_asked.sample();
    end
  endfunction

  // Both were requested, the link is up, and FDI hasn't moved
  protected virtual function void check_end();
    if (owed_link_is_over)
      foreach (owed_since[target]) judge_owed(target, 0);
    if (is_active(link.rdi) && linkreset_asked.size() != 0 && has_waited())
      judge(link.fdi == StatusDisabled);
  endfunction
endclass
