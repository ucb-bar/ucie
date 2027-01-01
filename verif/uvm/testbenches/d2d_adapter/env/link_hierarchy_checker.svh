typedef enum int {
  LinkHierarchyActiveNeedsRdi,
  LinkHierarchyNoActiveAsRdiLeaves,
  LinkHierarchyNoWordAsRdiLeaves,
  LinkHierarchyFdiReturnsToActive,
  LinkHierarchyFdiWaitsForRdi,
  LinkHierarchyRetrainFromRdi,
  LinkHierarchyRetrainReachesFdi,
  LinkHierarchyRetrainExitAfterFdi,
  LinkHierarchyLinkErrorFromRdi,
  LinkHierarchyLinkErrorReachesFdi,
  LinkHierarchyFdiLeavesOnLinkError,
  LinkHierarchyFdiLeavesWithRdi,
  LinkHierarchyAgreedExitInTime,
  LinkHierarchyExitWaitEndsInTime,
  LinkHierarchyAnsweredExitFollowed,
  LinkHierarchyRemoteExitInTime,
  LinkHierarchyLinkErrorExitAfterFdi,
  LinkHierarchyLinkErrorExitNeedsRdi,
  LinkHierarchyLinkErrorExitHasRequest,
  LinkHierarchyRdiExitReachesFdi,
  LinkHierarchyFdiExitReachesRdi,
  LinkHierarchyLocalExitReachesRdi,
  LinkHierarchyOldLinkExitRequestedOfRdi,
  LinkHierarchyNoWordFromOldLink,
  LinkHierarchyExitRequestFollowsFdi,
  LinkHierarchyHeldExitUsesLink,
  LinkHierarchyErrorPassedDown,
  LinkHierarchyErrorHasCause,
  LinkHierarchyRetrainRequestHasCause,
  LinkHierarchyRetrainRequestPassedDown,
  LinkHierarchyCanceledRetrainNotRepeated
} link_hierarchy_rule_e;

// Checks the fixed order in which the state machines of FDI and RDI follow each
// other. The one of FDI is above the one of RDI
class link_hierarchy_checker extends adapter_checker #(link_hierarchy_rule_e);
  `uvm_component_utils(link_hierarchy_checker)

  // These know other reasons for the end of a link
  adapter_message_checker message_checker;
  mailbox_checker mailbox_judge;
  spoiled_packet_checker spoiled_judge;
  parameter_exchange_checker exchange_checker;
  exit_priority_checker priority_judge;

  // Time that the layers around the Adapter take for an answer
  layer_link_status fdi_link;
  layer_link_status rdi_link;

  // RDI is in LinkReset or Disabled, and FDI is still up
  local exit_time owed_exit;
  local int unsigned longest_exit;

  // Both dies have agreed on an exit, and FDI is still up
  protected exit_time agreed_exit;

  // Our answer was sent, and RDI hasn't left since
  local realtime exit_awaited_since;
  protected realtime exit_waited;

  // Our answer left with FDI in Reset, and FDI has to enter the state of the
  // answer
  protected exit_time answered_exit;

  // Remote has requested an exit with RDI down, so FDI doesn't have to wait
  protected exit_time remote_exit;
  local virtual fdi_if fdi_vif;
  local virtual rdi_if rdi_vif;

  // RDI is in Retrain and FDI has yet to follow
  local bit retrain_is_owed;

  // PHY, the registers or a timer gave the Adapter another reason to end
  // this link
  local bit link_end_has_cause;

  // PHY has stalled RDI in Active. The handshake may end long before the
  // state changes
  local bit rdi_is_leaving;
  local bit rdi_stall_ended;

  // `answered_in_gap` is set if our answer fell between the end of a stall and
  // the next action of RDI. `exits_out_of_gap` counts how often RDI then left
  // Active
  local bit answered_in_gap;
  local int unsigned exits_out_of_gap;
  local bit word_was_offered;

  // `fdi_is_stalled` covers the stall that the Adapter requests on FDI.
  // `fdi_should_carry_on` is set if RDI continued in Active since that stall
  // began
  local bit fdi_is_stalled;
  local bit fdi_should_carry_on;

  // Until pl_trdy rises on RDI it is open whether RDI continues or leaves
  // Active, and a pl_trdy that was high during the stall is no such sign. The
  // stall of FDI may end before that only if FDI then changes its state, and
  // not if it continues in Active or is stalled again
  local bit fdi_ended_early;

  // Adapter can't react yet to a stall that has just begun
  local realtime rdi_stalled_at;

  // States of FDI since RDI entered its present one
  local bit fdi_visited[state_status_e];

  // Requested and not yet on RDI
  local bit link_error_pending;
  local realtime link_error_raised;
  local bit retrain_pending;

  // Lowest state that one side has entered and the other has yet to follow
  local link_depth_e fdi_owes;
  local link_depth_e rdi_owes;

  // FDI went down without a link and without a training, so the PHY has no
  // other reason than a request to take RDI there
  local bit rdi_owes_alone;

  // Lowest state of RDI since its last Active
  local link_depth_e rdi_depth;

  // Lowest state of FDI since its last Active that RDI never reached. "The
  // Adapter must keep track of the most-recent previous state"
  local link_depth_e exit_to_pass_on;

  // RDI already requests LinkError from the PHY
  local bit rdi_asks_linkerror;

  // Protocol Layer has requested an exit from LinkError. The request is
  // valid for the present LinkError of RDI and for no later one
  protected bit exit_is_asked;
  local bit exit_was_asked;
  local bit exit_request_is_judged;
  local bit judged_as_asked;
  local int unsigned clocks_in_error;

  // Clocks for which Active was requested on RDI in LinkError before FDI was
  // there
  protected int unsigned clocks_ahead_of_fdi;

  // Lowest state that FDI entered alone after its link had ended on RDI, until
  // the Adapter requests the same of RDI. The remote has no other way to learn
  // of it
  local link_depth_e untold_exit;
  local logic [3:0] untold_status;
  local realtime untold_since;
  local logic [3:0] rdi_request;

  // RDI is in LinkError and FDI has yet to leave Active. `longest_delay` is the
  // longest time that this took
  local bit fdi_has_to_leave;
  local realtime linkerror_since;
  local realtime longest_delay;

  // FDI hasn't been in Active since RDI went down, so no word may be sent on
  // RDI
  local bit has_no_words;

  // Error in the registers that has to end the link
  local bit software_ends_link;

  // Adapter may pass on a pulse that arrives while FDI is still in
  // LinkError
  local realtime fdi_error_at;

  // Registers report a fatal error to the Protocol Layer, and the time of
  // the last report. The checker of the registers sets these
  bit fatal_error_stands;
  realtime fatal_error_at = -1s;

  // Last packet that was sent without a credit
  realtime overflow_at = -1s;

  // PHY may report a fatal error up to the last clock of LinkError
  local realtime phy_error_at;
  local realtime restarted_at;

  // Protocol Layer requested an exit while the link came up, and RDI hasn't
  // been in Active since
  local bit exit_is_held;

  // Same request, once RDI has entered Active
  local bit held_exit_has_link;

  // Retrain that RDI enters or is in was requested
  local bit retrain_has_cause;

  // Reset of the controller ended a Retrain, and the next link must not
  // repeat it
  protected bit retrain_was_cut_off;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", fdi_vif))
      `uvm_fatal("no_interface", "no fdi_if named vif")
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no rdi_if named vif")
    owed_exit = exit_time::type_id::create("owed_exit");
    owed_exit.cfg = cfg;
    owed_exit.forgives_silences = 1;
    owed_exit.forgives_every_silence = 1;
    agreed_exit = exit_time::type_id::create("agreed_exit");
    agreed_exit.cfg = cfg;
    agreed_exit.counts_late_edges = 1;
    agreed_exit.forgives_silences = 1;
    answered_exit = exit_time::type_id::create("answered_exit");
    answered_exit.cfg = cfg;
    answered_exit.forgives_silences = 1;
    remote_exit = exit_time::type_id::create("remote_exit");
    remote_exit.cfg = cfg;
    remote_exit.forgives_silences = 1;
  endfunction

  virtual task run_phase(uvm_phase phase);
    count_exit_clocks();
  endtask

  virtual function string rule_name(link_hierarchy_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    if (!link.registers_survived) retrain_was_cut_off = 0;
    link_error_pending = 0;
    rdi_asks_linkerror = 0;
    retrain_pending = 0;
    retrain_has_cause = 0;
    retrain_is_owed = 0;
    forget_rdi_stall();
    fdi_is_stalled = 0;
    fdi_ended_early = 0;
    fdi_should_carry_on = 0;
    link_end_has_cause = 0;
    software_ends_link = 0;
    fdi_error_at = -cfg.reaction_time() - cfg.clock_period;
    phy_error_at = -cfg.crossing_time() - cfg.clock_period;
    restarted_at = $realtime;
    fdi_owes = LinkDepthUp;
    owed_exit.stop();
    agreed_exit.stop();
    answered_exit.stop();
    remote_exit.stop();
    exit_awaited_since = 0;
    exit_waited = 0;
    rdi_owes = LinkDepthUp;
    rdi_depth = LinkDepthUp;
    exit_to_pass_on = LinkDepthUp;
    exit_is_held = 0;
    held_exit_has_link = 0;
    untold_exit = LinkDepthUp;
    rdi_request = RequestNop;
    has_no_words = 1;
    fdi_has_to_leave = 0;
    rdi_link.is_up_above = 0;
    fdi_visited.delete();
  endfunction

  // Without a training there is no remote to agree with
  local function void follow_held_exit();
    bit is_asked = link.fdi == StatusReset &&
                   link.fdi_request inside {RequestLinkReset,
                                            RequestDisabled};
    if (!is_asked || is_link_down(link.rdi) && !link.is_coming_up) begin
      exit_is_held = 0;
      held_exit_has_link = 0;
    end else if (link.is_coming_up) exit_is_held = 1;
    else if (exit_is_held && is_active(link.rdi)) begin
      exit_is_held = 0;
      held_exit_has_link = 1;
    end
  endfunction

  // "It is recommended to wait for training to complete" before the exit. An
  // exit that began just before the training is completed without the remote
  local function void check_held_exit();
    if (link.fdi inside {StatusLinkReset, StatusDisabled} &&
        link_depth(link.fdi) != fdi_owes &&
        !was_lately(link.remote_is_gone) &&
        (exit_is_held || held_exit_has_link))
      `AGENT_CHECK_RULE(LinkHierarchyHeldExitUsesLink, held_exit_has_link,
                  ("expected RDI in Active before FDI is in %s, actual %s",
                   status_name(link.fdi), status_name(link.rdi)))
    exit_is_held = 0;
    held_exit_has_link = 0;
  endfunction

  local function bit has_reached(bit visited[state_status_e],
                                 logic [3:0] status);
    foreach (visited[state])
      if (visited[state] && link_depth(state) >= link_depth(status)) return 1;
    return 0;
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (answered_in_gap && is_active(from) && !is_active(link.rdi))
      note_exit_out_of_gap();
    settle_rdi_stall();
    fdi_should_carry_on = 0;
    settle_fdi_delay();
    note_owed_exit();
    if (from == StatusLinkError)
      `AGENT_CHECK_RULE(LinkHierarchyLinkErrorReachesFdi, has_reached(fdi_visited, from),
                  ("expected FDI to go to LinkError before RDI leaves, %s",
                   {"actual ", status_name(link.fdi)}))
    if (from == StatusRetrain && link.rdi == StatusActive)
      `AGENT_CHECK_RULE(LinkHierarchyRetrainExitAfterFdi, !is_active(link.fdi),
                  ("expected FDI out of Active before RDI is back in it, %s",
                   {"actual ", status_name(link.fdi)}))

    // Active that the Adapter hasn't requested is no new link
    if (is_active(link.rdi) && !is_active(from) &&
        item.past.lp_state_req == RequestActive) check_fdi_exit();
    settle_untold_exit(link.rdi);
    if (is_link_down(link.rdi)) has_no_words = 1;
    if (link_depth(link.rdi) > fdi_owes &&
        link_depth(link.rdi) > link_depth(link.fdi))
      fdi_owes = link_depth(link.rdi);
    if (is_active(link.rdi)) rdi_depth = LinkDepthUp;
    else if (link_depth(link.rdi) > rdi_depth) rdi_depth = link_depth(link.rdi);
    if (rdi_owes != LinkDepthUp && link_depth(link.rdi) >= rdi_owes) begin
      judge_rdi_exit(1);
      rdi_owes = LinkDepthUp;
    end
    if (link_depth(link.rdi) >= exit_to_pass_on) exit_to_pass_on = LinkDepthUp;
    fdi_visited.delete();
    fdi_visited[state_status_e'(link.fdi)] = 1;
    follow_held_exit();
    if (link.rdi == StatusLinkError) begin
      settle_link_error();
      rdi_asks_linkerror = 0;
    end
    if (link.rdi == StatusRetrain && retrain_pending)
      `AGENT_CHECK_RULE(LinkHierarchyRetrainRequestPassedDown, 1, ("never reported"))
    retrain_is_owed = link.rdi == StatusRetrain && is_active(link.fdi);
    if (is_link_down(link.rdi)) link_end_has_cause = 0;
    if (is_active(from) && !is_active(link.rdi)) settle_cut_off_retrain();
    if (!is_active(link.rdi)) retrain_pending = 0;
    else if (!is_active(from)) retrain_has_cause = 0;
  endfunction

  // From here on FDI has to meet one of the two limits
  local function void note_exit_out_of_gap();
    exits_out_of_gap++;
    answered_in_gap = 0;
    situation_log::note("exit_out_of_old_stall");
  endfunction

  local function void forget_rdi_stall();
    rdi_is_leaving = 0;
    rdi_stall_ended = 0;
    word_was_offered = 0;
  endfunction

  // RDI has left or continues, and no rule was violated in between
  local function void settle_rdi_stall();
    if (rdi_stall_ended && !is_active(link.fdi))
      `AGENT_CHECK_RULE(LinkHierarchyNoActiveAsRdiLeaves, 1, ("never reported"))
    if (rdi_is_leaving && fdi_is_stalled)
      `AGENT_CHECK_RULE(LinkHierarchyFdiWaitsForRdi, 1, ("never reported"))
    if (rdi_is_leaving && !word_was_offered)
      `AGENT_CHECK_RULE(LinkHierarchyNoWordAsRdiLeaves, 1, ("never reported"))
    forget_rdi_stall();
  endfunction

  local function void settle_fdi_stall();
    if (fdi_should_carry_on)
      `AGENT_CHECK_RULE(LinkHierarchyFdiReturnsToActive, 1, ("never reported"))
    fdi_should_carry_on = 0;
    fdi_is_stalled = 0;
  endfunction

  // "Retrain must be propagated to all Adapter LSMs that are in Active state."
  local function bit is_link_end_explained();
    adapter_timeout_s timeouts[$];
    realtime crossing = cfg.crossing_time() + cfg.clock_period;
    realtime timeout = cfg.earliest(cfg.handshake_timeout);
    message_checker.list_timeouts(timeouts);
    return link_error_pending || link_end_has_cause || timeouts.size() != 0 ||
           fdi_link.asks_linkerror || software_ends_link ||
           $realtime - fdi_error_at <= cfg.reaction_time() ||
           $realtime - phy_error_at <= cfg.crossing_time() ||
           fatal_error_stands ||
           $realtime - fatal_error_at <= cfg.reaction_time() ||
           $realtime - overflow_at <= cfg.reaction_time() ||
           fdi_link.has_waited(timeout, crossing) ||
           rdi_link.has_waited(timeout, crossing) ||
           exchange_checker.is_overdue() || exchange_checker.has_failed() ||
           mailbox_judge.may_have_lost_too_many() ||
           spoiled_judge.has_seen_one();
  endfunction

  // "Internal LinkError conditions" are left to the design, but a link that
  // ends for none of the reasons known here is lost without need. The testbench
  // may observe a reason a moment late
  local function void judge_link_error();
    if (is_link_end_explained()) begin
      `AGENT_CHECK_RULE(LinkHierarchyErrorHasCause, 1, ("never reported"))
      return;
    end
    fork
      begin
        realtime raised = $realtime;
        #(cfg.crossing_time() + cfg.narrow_bus_time());
        if (restarted_at < raised)
          `AGENT_CHECK_RULE(LinkHierarchyErrorHasCause, is_link_end_explained(),
                      ("expected a reason for lp_linkerror, actual none"))
      end
    join_none
  endfunction

  // Retrain of FDI has no time limit, but an Adapter that ends the link
  // instead has never passed it on
  local function void check_owed_retrain();
    if (is_link_end_explained()) return;
    `AGENT_CHECK_RULE(LinkHierarchyRetrainReachesFdi, 0,
                ("expected FDI in Retrain after %0t of it on RDI, actual %s",
                 $realtime - link.rdi_since,
                 "Active until the Adapter requested LinkError"))
  endfunction

  local function void settle_cut_off_retrain();
    if (retrain_was_cut_off)
      `AGENT_CHECK_RULE(LinkHierarchyCanceledRetrainNotRepeated, 1, ("never reported"))
    retrain_was_cut_off = 0;
  endfunction

  // The other side has no time limit, but it has to follow before a new link
  local function void check_fdi_exit();
    if (fdi_owes != LinkDepthUp)
      `AGENT_CHECK_RULE(LinkHierarchyRdiExitReachesFdi, 0,
                  ("expected FDI to follow RDI down before a new link, %s",
                   {"actual ", status_name(link.fdi)}))
    fdi_owes = LinkDepthUp;
  endfunction

  local function void check_rdi_exit();
    if (rdi_owes != LinkDepthUp) judge_rdi_exit(0);
    rdi_owes = LinkDepthUp;
  endfunction

  // "If all the Adapter LSMs have moved to a common state of LinkReset/Disabled
  // or LinkError, then RDI is taken to the corresponding state"
  local function void judge_rdi_exit(bit is_followed);
    `AGENT_CHECK_RULE(rdi_owes_alone
                      ? LinkHierarchyLocalExitReachesRdi : LinkHierarchyFdiExitReachesRdi,
                is_followed,
                ("expected RDI to follow FDI down before a new link, %s",
                 {"actual ", status_name(link.rdi)}))
  endfunction

  // RDI needn't enter a state again that it has been in since the last link.
  // This also holds for an FDI that only follows RDI, even if RDI is already
  // back in Reset
  local function void note_rdi_debt(bit is_following);
    bit is_alone = was_lately(link.remote_is_gone);
    if (link_depth(link.fdi) <= rdi_owes ||
        (is_alone || is_following) && link_depth(link.fdi) <= rdi_depth) return;
    rdi_owes = link_depth(link.fdi);
    rdi_owes_alone = is_alone;
  endfunction

  // "If all the Adapter LSMs have moved to a common state of LinkReset/Disabled
  // or LinkError, then RDI is taken to the corresponding state"
  local function void note_untold_exit();
    if (!link.was_on_old_link || link.fdi_request == RequestActive ||
        !(link.fdi inside {StatusLinkReset, StatusDisabled}) ||
        link_depth(link.fdi) <= rdi_depth) return;
    untold_exit = link_depth(link.fdi);
    untold_status = link.fdi;
    untold_since = $realtime;
    settle_untold_exit(rdi_request);
  endfunction

  // Request for a lower state is sufficient, and so is the state itself
  local function void settle_untold_exit(logic [3:0] reached);
    if (untold_exit == LinkDepthUp || link_depth(reached) < untold_exit) return;
    `AGENT_CHECK_RULE(LinkHierarchyOldLinkExitRequestedOfRdi, 1, ("never reported"))
    untold_exit = LinkDepthUp;
  endfunction

  // Once the Protocol Layer requests the next link, the Adapter needn't request
  // the exit any more. The spec has no limit for it, so the reaction time is a
  // limit of the testbench
  local function void check_untold_exit();
    if (untold_exit != LinkDepthUp &&
        $realtime - untold_since > cfg.reaction_time())
      `AGENT_CHECK_RULE(LinkHierarchyOldLinkExitRequestedOfRdi, 0,
                  ("expected a request on RDI to follow FDI to %s in %0.0f clocks, %s",
                   status_name(untold_status), cfg.reaction_time() /
                   cfg.clock_period, {"the testbench's own limit, actual ",
                                      request_name(rdi_request)}))
    untold_exit = LinkDepthUp;
  endfunction

  // Word may show in LinkError while FDI is up, so FDI has to leave in time.
  // The Protocol Layer can't extend this limit
  local function void settle_fdi_delay();
    realtime delay = $realtime - linkerror_since;
    if (!fdi_has_to_leave) return;
    fdi_has_to_leave = 0;
    if (delay > longest_delay) longest_delay = delay;
    `AGENT_CHECK_RULE(LinkHierarchyFdiLeavesOnLinkError,
                delay <= cfg.get_linkerror_limit() * cfg.clock_period,
                ("expected FDI out of Active %0d clocks after LinkError, %s",
                 cfg.get_linkerror_limit(),
                 $sformatf("the testbench's own limit, actual %0.0f",
                           delay / cfg.clock_period)))
  endfunction

  // Spec has no time for these either. FDI may enter Active in the clock in
  // which RDI goes down, and the monitors may report either of them first
  local function void note_owed_exit();
    fdi_has_to_leave = link.rdi == StatusLinkError && is_active(link.fdi);
    linkerror_since = $realtime;
    owed_exit.stop();
    if (link.rdi inside {StatusLinkReset, StatusDisabled} &&
        is_active(link.fdi)) owed_exit.start();
  endfunction

  // Time of the Protocol Layer for an answer isn't limited. The same
  // applies to a PHY that has stalled RDI, until RDI continues or leaves
  local task count_exit_clocks();
    forever @(fdi_vif.monitor_cb) begin
      follow_linkerror_exit();
      follow_agreed_exit();
      owed_exit.count(protocol_layer_owes());

      // Reported at once, as an FDI that never leaves would only show as the
      // end of the run
      if (cfg.limits_exit_time && owed_exit.is_running &&
          !owed_exit.is_in_time()) settle_owed_exit();
      agreed_exit.count(protocol_layer_owes() || rdi_is_leaving);
      follow_answered_exit();
      answered_exit.count(protocol_layer_owes());
      follow_remote_exit();
      remote_exit.count(protocol_layer_owes());
    end
  endtask

  // "error state requires the lower layer to remain in LinkError"
  protected virtual function void judge_linkerror_left(bit rdi_has_left);
    `AGENT_CHECK_RULE(LinkHierarchyLinkErrorExitNeedsRdi, rdi_has_left,
                ("expected FDI in LinkError for as long as RDI is, actual %s",
                 status_name(link.fdi)))
  endfunction

  // "lp_state_req == Active and lp_linkerror = 0, while pl_state_sts ==
  // LinkError AND minimum residency requirements are met", which is at least 16
  // ms. So a request that is still high from the state before is harmless if it
  // falls well before that. From the second clock on in which both interfaces
  // are in LinkError the request has to be a new one. This limit is ours, as
  // the spec has none
  //
  // New error of the Protocol Layer cancels its earlier request. The clocks
  // are counted at the pins, as the monitors report the same clock in no fixed
  // order
  local function void follow_linkerror_exit();
    layer_pins_s fdi = fdi_vif.monitor_cb.pins;
    layer_pins_s rdi = rdi_vif.monitor_cb.pins;
    bit fdi_is_there = fdi.pl_state_sts === StatusLinkError;
    bit is_held = !fdi_is_there || fdi.lp_linkerror !== 0;
    if (rdi.pl_state_sts !== StatusLinkError ||
        rdi_vif.monitor_cb.reset !== 0) begin
      clocks_in_error = 0;
      clocks_ahead_of_fdi = 0;
      exit_was_asked = 0;
      exit_request_is_judged = 0;
      return;
    end
    if (!fdi_is_there) clocks_in_error = 0;
    else if (clocks_in_error < 2) clocks_in_error++;
    follow_request_ahead(!fdi_is_there && rdi.lp_linkerror === 0 &&
                         rdi.lp_state_req === RequestActive);
    exit_is_asked = exit_was_asked ||
                    !is_held && fdi.lp_state_req === RequestActive;
    exit_was_asked = exit_is_asked && !is_held;
    if (rdi.lp_state_req !== RequestActive || rdi.lp_linkerror !== 0)
      exit_request_is_judged = 0;
    else if (clocks_in_error == 2 && (!exit_request_is_judged ||
                                      judged_as_asked && !exit_is_asked)) begin
      exit_request_is_judged = 1;
      judged_as_asked = exit_is_asked;
      judge_linkerror_exit();
    end
  endfunction

  // "Adapter must not request LinkError exit on RDI before all the relevant
  // Adapter LSMs and CXL vLSMs have transitioned to LinkError". A request from
  // before LinkError may last as long as FDI may take to follow
  local function void follow_request_ahead(bit is_ahead);
    int unsigned limit = cfg.get_linkerror_limit();
    if (is_ahead) clocks_ahead_of_fdi++;
    if (is_ahead ? clocks_ahead_of_fdi == limit + 1
                 : clocks_ahead_of_fdi inside {[1:limit]})
      judge_request_ahead();
    if (!is_ahead) clocks_ahead_of_fdi = 0;
  endfunction

  protected virtual function void judge_request_ahead();
    `AGENT_CHECK_RULE(LinkHierarchyLinkErrorExitAfterFdi,
                clocks_ahead_of_fdi <= cfg.get_linkerror_limit(),
                ("expected FDI in LinkError or no request for Active, %s",
                 $sformatf("actual one for %0d clocks", clocks_ahead_of_fdi)))
  endfunction

  protected virtual function void judge_linkerror_exit();
    `AGENT_CHECK_RULE(LinkHierarchyLinkErrorExitHasRequest, exit_is_asked,
                ("expected no request for Active on RDI, as the Protocol %s",
                 "Layer hasn't requested it in this LinkError, actual one"))
  endfunction

  // Once RDI is down as well, FDI follows RDI. Until RDI leaves Active the
  // remote may still send, even if the PHY stalls in the meantime
  local function void follow_agreed_exit();
    bit is_agreed = message_checker.exit_is_agreed() && !is_link_down(link.rdi);
    answered_in_gap = message_checker.exit_is_agreed() && rdi_stall_ended &&
                      !agreed_exit.is_running && is_active(link.fdi);
    if (!is_agreed) begin
      // RDI left first, but only to follow FDI, so FDI was late
      if (!agreed_exit.is_in_time()) judge_agreed_exit();
      agreed_exit.stop();
    end else if (!agreed_exit.is_running &&
                 (message_checker.exit_is_due() || has_sign_to_leave()))
      agreed_exit.start();
    follow_exit_wait(is_agreed && !agreed_exit.is_running &&
                     !receiver_is_shutting());
  endfunction

  // After our answer the remote's PHY takes RDI down. A request of our own may
  // be open as well, and the spec only says "once the necessary conditions are
  // met". The Adapter may count the answer to that request as one of these
  // conditions, so the time starts only with that answer. The time is a limit
  // of the testbench
  local function bit has_sign_to_leave();
    return !message_checker.awaits_exit_answer() && !is_active(link.rdi);
  endfunction

  // PHY may stall for a reason of its own. If RDI then continues in Active
  // the remote may still send, whenever our answer was sent
  local function void note_stall_in_exit();
    if (!message_checker.exit_is_agreed() || message_checker.exit_is_due() ||
        !is_active(link.fdi)) return;
    situation_log::note(
        message_checker.no_exit_agreed_before(rdi_link.stall_asked_at)
            ? "exit_waits_past_early_stall" : "exit_waits_past_late_stall");
  endfunction

  // Adapter no longer waits for words, and the Protocol Layer has no limit
  // for its part
  local function bit receiver_is_shutting();
    return fdi_vif.monitor_cb.pins.pl_rx_active_req === 0 &&
           fdi_vif.monitor_cb.pins.lp_rx_active_sts === 1;
  endfunction

  // Remote's last words may take long, but the timeout of the Adapter ends
  // the wait for them
  local function void follow_exit_wait(bit is_waiting);
    if (is_waiting) begin
      if (exit_awaited_since == 0) exit_awaited_since = $realtime;
      exit_waited = $realtime - exit_awaited_since;
    end else begin
      if (exit_awaited_since != 0) judge_exit_wait();
      exit_awaited_since = 0;
      exit_waited = 0;
    end
  endfunction

  protected virtual function void judge_exit_wait();
    if (cfg.handshake_timeout != 0 && cfg.limits_exit_time)
      `AGENT_CHECK_RULE(LinkHierarchyExitWaitEndsInTime, exit_waited <= longest_exit_wait(),
                  ("expected FDI down %0t after our answer, actual %0t",
                   longest_exit_wait(), exit_waited))
  endfunction

  // After that FDI still needs the time for its exit
  protected function realtime longest_exit_wait();
    return cfg.latest(cfg.handshake_timeout) +
           agreed_exit.limit() * cfg.clock_period;
  endfunction

  local function void follow_answered_exit();
    if (message_checker.owes_answered_exit()) begin
      if (!answered_exit.is_running) answered_exit.start();
    end else if (answered_exit.is_running) begin
      judge_answered_exit();
      answered_exit.stop();
    end
  endfunction

  local function void follow_remote_exit();
    if (priority_judge.has_to_follow_now()) begin
      if (!remote_exit.is_running) remote_exit.start();
    end else if (remote_exit.is_running) begin
      judge_remote_exit();
      remote_exit.stop();
    end
  endfunction

  protected virtual function void judge_remote_exit();
    if (cfg.limits_exit_time)
      `AGENT_CHECK_RULE(LinkHierarchyRemoteExitInTime, remote_exit.is_in_time(),
                  ("expected FDI in the state requested by the remote in %0d clocks, %s %0d",
                   remote_exit.limit(), "the testbench's own limit, actual",
                   remote_exit.clocks))
    if (cfg.limits_exit_time) remote_exit.note_use();
  endfunction

  protected virtual function void judge_answered_exit();
    `AGENT_CHECK_RULE(LinkHierarchyAnsweredExitFollowed,
                !cfg.limits_exit_time || answered_exit.is_in_time(),
                ("expected FDI to follow our answer within %0d clocks, %s %0d",
                 answered_exit.limit(), "the testbench's own limit, actual",
                 answered_exit.clocks))
    if (answered_exit.silences_forgiven != 0)
      situation_log::note("answered_exit_past_lone_edges");
    if (cfg.limits_exit_time) answered_exit.note_use();
  endfunction

  // FDI may still pass through Active then, but it can't stay there
  protected virtual function void judge_agreed_exit();
    if (cfg.limits_exit_time && agreed_exit.is_running) begin
      `AGENT_CHECK_RULE(LinkHierarchyAgreedExitInTime, agreed_exit.is_in_time(),
                  ("expected FDI down %0d clocks after the agreement, %s %0d",
                   agreed_exit.limit(), "the testbench's own limit, actual",
                   agreed_exit.clocks))
      if (agreed_exit.silences_forgiven != 0)
        situation_log::note("exit_past_lone_edges");
      agreed_exit.note_use();
    end
  endfunction

  local function bit protocol_layer_owes();
    return fdi_vif.monitor_cb.pins.pl_stallreq !=
           fdi_vif.monitor_cb.pins.lp_stallack ||
           fdi_vif.monitor_cb.pins.pl_rx_active_req !=
           fdi_vif.monitor_cb.pins.lp_rx_active_sts ||
           fdi_vif.monitor_cb.pins.pl_clk_req !=
           fdi_vif.monitor_cb.pins.lp_clk_ack;
  endfunction

  local function void settle_owed_exit();
    if (!owed_exit.is_running) return;
    owed_exit.stop();
    if (owed_exit.clocks_in_all > longest_exit)
      longest_exit = owed_exit.clocks_in_all;
    if (!cfg.limits_exit_time) return;
    `AGENT_CHECK_RULE(LinkHierarchyFdiLeavesWithRdi, owed_exit.is_in_time(),
                ("expected FDI out of Active %0d clocks after RDI, or %0d %s",
                 owed_exit.limit(), owed_exit.limit_in_all(),
                 $sformatf("%s, the testbench's own limits, actual %0d and %0d",
                           "with every silence", owed_exit.clocks,
                           owed_exit.clocks_in_all)))
    if (owed_exit.silences_forgiven != 0)
      situation_log::note("owed_exit_past_lone_edges");
    owed_exit.note_use();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("exit_delay",
              $sformatf("FDI left Active at most %0d clocks after RDI, %s %0d",
                        longest_exit, "limit", owed_exit.limit_in_all()),
              UVM_LOW)
    if (exits_out_of_gap != 0)
      `uvm_info("old_stalls", $sformatf(
          "RDI left %0d times out of a stall older than our answer",
          exits_out_of_gap), UVM_LOW)
    `uvm_info("linkerror_delay",
              $sformatf("FDI left Active at most %0.0f clocks after LinkError",
                        longest_delay / cfg.clock_period), UVM_LOW)
    report_uses(LinkHierarchyFdiLeavesWithRdi, owed_exit);
    report_uses(LinkHierarchyAgreedExitInTime, agreed_exit);
    report_uses(LinkHierarchyAnsweredExitFollowed, answered_exit);
    report_uses(LinkHierarchyRemoteExitInTime, remote_exit);
  endfunction

  local function void report_uses(link_hierarchy_rule_e rule, exit_time timer);
    `uvm_info("rule_excused", $sformatf("%s excused %0d", rule_id(rule),
                                        timer.uses), UVM_LOW)
  endfunction

  // At the start of LinkError, words may still drain in the stall handshake
  local function void check_offer(layer_event item);
    if (item.now.pl_state_sts == StatusLinkError && item.now.pl_stallreq ||
        link.rdi == StatusLinkError && rdi_link.may_show_words ||
        has_no_words && $realtime - link.went_down_at <= cfg.crossing_time())
      return;
    `AGENT_CHECK_RULE(LinkHierarchyNoWordFromOldLink, !has_no_words,
                ("expected lp_valid 0 until FDI is in Active again, actual %s",
                 $sformatf("1 with RDI in %s and FDI in %s",
                           status_name(link.rdi), status_name(link.fdi))))
  endfunction

  local function void settle_link_error();
    if (link_error_pending)
      `AGENT_CHECK_RULE(LinkHierarchyErrorPassedDown, 1, ("never reported"))
    link_error_pending = 0;
  endfunction

  local function void check_link_error();
    if (link_error_pending)
      `AGENT_CHECK_RULE(LinkHierarchyErrorPassedDown, 0,
                  ("expected lp_linkerror passed on to RDI, actual FDI in %s",
                   status_name(link.fdi)))
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    bit is_following;

    // LinkError has the highest priority, so the missed state is owed only from
    // here on
    if (from == StatusLinkError && link_depth(link.missed_exit) > fdi_owes)
      fdi_owes = link_depth(link.missed_exit);
    is_following = fdi_owes != LinkDepthUp;

    // If RDI fails again in the clock in which FDI leaves the previous
    // LinkError, that visit of FDI doesn't count for the new one
    if (from == StatusLinkError && link.rdi == StatusLinkError &&
        link.rdi_since == $realtime) fdi_visited.delete(StatusLinkError);
    fdi_visited[state_status_e'(link.fdi)] = 1;
    rdi_link.is_up_above = is_active(link.fdi);
    if (!is_active(link.fdi)) begin
      settle_fdi_delay();
      settle_owed_exit();
    end else if (!is_active(from)) note_owed_exit();
    if (is_link_down(link.fdi)) begin
      judge_agreed_exit();
      agreed_exit.stop();
    end
    fdi_is_stalled = 0;
    fdi_should_carry_on = 0;
    fdi_ended_early = 0;
    check_held_exit();
    if (retrain_is_owed && link.fdi == StatusRetrain)
      `AGENT_CHECK_RULE(LinkHierarchyRetrainReachesFdi, 1, ("never reported"))
    retrain_is_owed = link.rdi == StatusRetrain && is_active(link.fdi);
    if (fdi_owes != LinkDepthUp && link_depth(link.fdi) >= fdi_owes) begin
      `AGENT_CHECK_RULE(LinkHierarchyRdiExitReachesFdi, 1, ("never reported"))
      fdi_owes = LinkDepthUp;
    end
    if (is_active(link.fdi)) exit_to_pass_on = LinkDepthUp;
    else if (link_depth(link.fdi) > exit_to_pass_on)
      exit_to_pass_on = link_depth(link.fdi);
    note_rdi_debt(is_following);
    note_untold_exit();
    if (link.fdi == StatusActive && !is_active(from)) has_no_words = 0;

    // LinkError that RDI enters in this same clock comes too late to hold FDI
    if (from == StatusLinkError)
      judge_linkerror_left(link.rdi != StatusLinkError ||
                           link.rdi_since == $realtime);
    case (link.fdi)
      StatusActive: if (!is_active(from)) begin
        if (rdi_stall_ended)
          `AGENT_CHECK_RULE(LinkHierarchyNoActiveAsRdiLeaves, 0,
                      ("expected FDI to wait for RDI to move, actual %s",
                       "Active after the stall and before the move"))
        `AGENT_CHECK_RULE(LinkHierarchyActiveNeedsRdi, was_lately(link.rdi_active),
                    ("expected RDI in Active, actual %s",
                     status_name(link.rdi)))
        if (is_active(link.rdi)) check_fdi_exit();
        check_rdi_exit();

        // PHY has no time limit here, but the request must have reached it
        // by now
        if ($realtime - link_error_raised > cfg.crossing_time())
          check_link_error();
      end
      StatusRetrain:
        `AGENT_CHECK_RULE(LinkHierarchyRetrainFromRdi,
                    link.was_rdi_in(StatusRetrain, cfg.crossing_time()),
                    ("expected RDI in Retrain, actual %s",
                     status_name(link.rdi)))
      StatusLinkError:
        `AGENT_CHECK_RULE(LinkHierarchyLinkErrorFromRdi,
                    link.was_rdi_in(StatusLinkError, cfg.crossing_time()),
                    ("expected RDI in LinkError, actual %s",
                     status_name(link.rdi)))
      default: ;
    endcase
  endfunction

  // Pulse is sufficient, and in LinkError it requests nothing new
  virtual function void note_fdi_event(layer_event item);
    if (item.kind == LayerEventLinkErrorRaised) fdi_error_at = $realtime;
    if (item.kind == LayerEventLinkErrorRaised && link.fdi != StatusLinkError &&
        link.rdi != StatusLinkError && !rdi_asks_linkerror) begin
      link_error_pending = 1;
      link_error_raised = $realtime;
    end
    if (item.kind == LayerEventStallAcknowledged && link.fdi == StatusActive)
      fdi_is_stalled = 1;
    if (item.kind == LayerEventStallFinished) begin
      settle_fdi_stall();

      // This isn't about the stall if FDI still has to leave for an older link.
      // The Adapter ends a stall by releasing its request, and a Protocol Layer
      // that withdraws its answer doesn't. The release counts, however late the
      // answer falls
      fdi_ended_early = item.now.pl_stallreq === 0 &&
                        link.fdi == StatusActive && fdi_owes == LinkDepthUp &&
                        link.rdi == StatusActive && rdi_is_leaving &&
                        fdi_link.stall_released_at - rdi_stalled_at >
                        cfg.crossing_time();
    end
    if (item.kind inside {LayerEventStallAcknowledged, LayerEventLinkResumed} &&
        fdi_ended_early) begin
      fdi_ended_early = 0;
      `AGENT_CHECK_RULE(LinkHierarchyFdiWaitsForRdi, 0,
                  ("expected FDI stalled until RDI continues or changes state, %s",
                   "actual end of the stall before that"))
    end
    if (item.kind == LayerEventRequestChanged) follow_held_exit();
    if (item.kind == LayerEventRequestChanged && link.fdi_request == RequestActive)
      check_untold_exit();
    if (item.kind == LayerEventRequestChanged && link.fdi_request == RequestRetrain &&
        link.fdi == StatusActive && is_active(link.rdi)) want_retrain();
  endfunction

  local function void want_retrain();
    retrain_pending = 1;
    retrain_has_cause = 1;
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    software_ends_link = item.settings.fatal_error ||
                         item.settings.link_down_error;
    if (item.is_timeout() || item.reports.remote_access_timeout ||
        software_ends_link) link_end_has_cause = 1;
    if (item.settings.retrain && !item.past_settings.retrain &&
        is_active(link.fdi) && is_active(link.rdi)) want_retrain();
  endfunction

  virtual function void note_rdi_event(layer_event item);
    logic [3:0] request = item.now.lp_state_req;
    if (item.kind == LayerEventStallAcknowledged && link.rdi == StatusActive) begin
      if (!rdi_is_leaving) rdi_stalled_at = $realtime;
      rdi_is_leaving = 1;
    end
    if (item.kind == LayerEventStallFinished) rdi_stall_ended = rdi_is_leaving;
    if (item.kind == LayerEventWordOfferedInGap) begin
      word_was_offered = 1;
      `AGENT_CHECK_RULE(LinkHierarchyNoWordAsRdiLeaves, 0,
                  ("expected lp_valid 0 from a stall to pl_trdy, actual 1"))
    end
    if (item.kind == LayerEventLinkResumed) begin
      note_stall_in_exit();
      settle_rdi_stall();
      fdi_should_carry_on = fdi_is_stalled;
    end
    if (item.now.pl_trainerror) begin
      link_end_has_cause = 1;
      phy_error_at = $realtime;
    end
    if (item.kind inside {LayerEventTrainingChanged, LayerEventPresenceChanged})
      follow_held_exit();
    if (item.kind == LayerEventResetStarted && retrain_has_cause &&
        (retrain_pending || link.rdi == StatusRetrain))
      retrain_was_cut_off = 1;
    if (item.kind == LayerEventLinkErrorRaised) begin
      if (link.rdi != StatusLinkError) judge_link_error();
      if (retrain_is_owed) check_owed_retrain();
      retrain_is_owed = 0;
      settle_link_error();
      rdi_asks_linkerror = link.rdi != StatusLinkError;
      settle_untold_exit(StatusLinkError);
    end
    if (item.kind == LayerEventWordOffered) check_offer(item);
    if (item.kind != LayerEventRequestChanged) return;
    rdi_request = request;
    settle_untold_exit(request);
    case (request)
      RequestActive: begin
        if (link.rdi == StatusRetrain)
          `AGENT_CHECK_RULE(LinkHierarchyRetrainExitAfterFdi, !is_active(link.fdi) ||
                      $realtime - link.fdi_since <= cfg.crossing_time(),
                      ("expected FDI out of Active before the request, %s",
                       {"actual ", status_name(link.fdi)}))
        if (link.rdi == StatusLinkError &&
            $realtime - link.rdi_since > cfg.crossing_time())
          `AGENT_CHECK_RULE(LinkHierarchyLinkErrorExitAfterFdi,
                      has_reached(fdi_visited, StatusLinkError),
                      ("expected FDI in LinkError before the request, %s",
                       {"actual ", status_name(link.fdi)}))
      end
      RequestRetrain: begin
        `AGENT_CHECK_RULE(LinkHierarchyRetrainRequestHasCause, retrain_has_cause,
                    ("expected a request on FDI or of software, actual neither"))
        if (retrain_was_cut_off && !retrain_has_cause)
          `AGENT_CHECK_RULE(LinkHierarchyCanceledRetrainNotRepeated, 0,
                      ("expected no Retrain that a reset had ended, actual %s",
                       "one on the next link"))
        retrain_was_cut_off = 0;
      end
      RequestLinkReset, RequestDisabled:
        `AGENT_CHECK_RULE(LinkHierarchyExitRequestFollowsFdi,
                    link_depth(link.fdi) >= link_depth(request) ||
                    exit_to_pass_on >= link_depth(request) ||
                    $realtime - link.fdi_since <= cfg.crossing_time(),
                    ("expected FDI to go there before %s, actual %s",
                     request_name(request), status_name(link.fdi)))
      default: ;
    endcase
  endfunction

  protected virtual function void check_end();
    check_fdi_exit();
    check_rdi_exit();
    check_untold_exit();
    check_link_error();
    if (!agreed_exit.is_in_time()) judge_agreed_exit();
    if (exit_waited > longest_exit_wait()) judge_exit_wait();
    if (remote_exit.is_running && !remote_exit.is_in_time())
      judge_remote_exit();
    if (answered_exit.is_running && !answered_exit.is_in_time())
      judge_answered_exit();
    if ($realtime - linkerror_since >
        cfg.get_linkerror_limit() * cfg.clock_period) settle_fdi_delay();

    // Adapter may still wait for lp_irdy, and then it hasn't requested the
    // stall yet
    if (fdi_is_stalled && is_active(link.rdi) &&
        (!rdi_is_leaving || rdi_stall_ended))
      `AGENT_CHECK_RULE(LinkHierarchyFdiReturnsToActive, 0,
                  ("expected the stall on FDI to end as RDI stays, actual %s",
                   "it lasts"))
    if (is_active(link.rdi)) settle_cut_off_retrain();
    if (retrain_pending)
      `AGENT_CHECK_RULE(LinkHierarchyRetrainRequestPassedDown, 0,
                  ("expected Retrain on RDI after a request, actual none"))
  endfunction
endclass
