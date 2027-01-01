// Gives one of the checkers a wrong observation, to show that its rule detects
// it. +error=NAME selects the fault, and +expect=ID the rule that it breaks
class adapter_access_error_test extends adapter_base_test;
  `uvm_component_utils(adapter_access_error_test)

  local access_fault_e fault;
  local faulty_access_scoreboard scoreboard;
  local faulty_mailbox_checker mailbox_judge;
  local faulty_spoiled_checker spoiled_judge;
  local faulty_message_checker message_checker;
  local faulty_hierarchy_checker hierarchy_checker;
  local faulty_data_scoreboard data_scoreboard;
  local faulty_priority_checker priority_judge;
  local faulty_training_checker training_checker;
  local faulty_software_checker software_checker;
  local faulty_link_checker link_checker;

  // Longer than any answer takes after lp_linkerror
  localparam int unsigned LATE_REQUEST = 10;
  localparam int unsigned EXIT_DELAY_LEAST = 45;
  localparam int unsigned EXIT_DELAY_MOST = 60;

  // Time for software to trigger an access after lp_linkerror
  localparam int unsigned ERROR_DELAY_LEAST = 130;
  localparam int unsigned ERROR_DELAY_MOST = 200;

  localparam int unsigned ROUNDS_MOST = 12;
  localparam int unsigned ROUNDS_EXTRA = 8;

  // Without its fault a run executes every round, and a round with long
  // timeouts has about sixty of them
  localparam int unsigned TIMEOUTS_A_ROUND = 100;
  localparam int unsigned SILENT_PERCENT = 40;
  localparam int unsigned THRESHOLD_MOST = 2;
  localparam int unsigned SLOW_READY_PERCENT = 20;
  localparam int unsigned READY_CLOCKS_MOST = 6;

  // Stalls in time, and an answer after more than the whole timeout. A late
  // Stall follows a few clocks after a timeout that is as short
  localparam int unsigned STALLS_LEAST = 2;
  localparam int unsigned STALLS_MOST = 4;
  localparam int unsigned STALL_LEAST_PERCENT = 55;
  localparam int unsigned STALL_MOST_PERCENT = 85;
  localparam int unsigned LATE_STALL_CLOCKS = 10;
  localparam int unsigned USUAL_TIME_EVERY = 6;

  // More than the delay through the Adapter in both directions explains
  localparam int unsigned CLOCKS_BEYOND = 6;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  local function bit is_of_mailbox();
    return fault inside {[AccessFaultSendsTwice:AccessFaultLosesResult]} && !is_on_pins();
  endfunction

  local function bit is_of_spoiled_packets();
    return fault inside {[AccessFaultHidesParityReport:AccessFaultEndsLinkForNothing]};
  endfunction

  local function bit is_of_hierarchy();
    return fault inside {[AccessFaultOffersOldWord:AccessFaultKeepsFdiUpInExit]} &&
           !is_on_pins();
  endfunction

  local function bit is_of_messages();
    return fault inside {[AccessFaultRequestsRdiForSleep:AccessFaultAnswersLateInRetrain]};
  endfunction

  local function bit is_of_priority();
    return fault inside {[AccessFaultStopsAtLinkReset:AccessFaultAnswersBehindTraffic]};
  endfunction

  local function bit is_of_words();
    return fault inside {[AccessFaultDelaysWordDown:AccessFaultShutsPathWithAnswer]};
  endfunction

  local function bit is_of_training();
    return fault inside {[AccessFaultHidesTraining:AccessFaultKeepsTraining]};
  endfunction

  local function bit is_of_software();
    return fault inside {[AccessFaultCompletesNothingOnFdi:AccessFaultReusesTagOnFdi]};
  endfunction

  local function bit is_in_tags();
    return fault inside {AccessFaultClearsTagsInLinkReset,
                         AccessFaultTakesAnswerOfResetAccess};
  endfunction

  local function bit is_endless();
    return fault inside {AccessFaultWaitsForEver, AccessFaultWaitsForEverToOffer,
                         AccessFaultWaitsForEverInReset};
  endfunction

  local function bit is_of_time();
    return fault inside {[AccessFaultGivesUpHandshakeSoon:AccessFaultGivesUpMailboxLate]};
  endfunction

  local function bit is_too_late();
    return fault inside {AccessFaultGivesUpHandshakeLate, AccessFaultGivesUpOfferLate,
                         AccessFaultGivesUpMailboxLate};
  endfunction

  local function int unsigned wrong_timeout();
    if (is_too_late()) return timeout_cycles + timeout_cycles / 2 +
                              CLOCKS_BEYOND;
    return timeout_cycles - CLOCKS_BEYOND;
  endfunction

  local function bit is_of_late_answers();
    return fault inside {AccessFaultIgnoresStall, AccessFaultLosesAnswer,
                         AccessFaultTakesLateStall} ||
           needs_broken_answers();
  endfunction

  local function bit needs_short_times();
    return fault inside {AccessFaultTakesLateStall, AccessFaultLosesAnswerAtLimit};
  endfunction

  local function bit needs_broken_answers();
    return fault inside {AccessFaultEndsWithBrokenAnswer, AccessFaultTakesBrokenAnswer};
  endfunction

  // Fault is on the pins, and the checker gets the true values
  local function bit is_on_pins();
    return fault inside {AccessFaultHidesOldExit, AccessFaultDropsErrorAfterOpening,
                         AccessFaultTakesOtherExit, AccessFaultRequestsInLinkError,
                         AccessFaultMissesCreditInRequest,
                         AccessFaultBlamesLinkResetForExchange,
                         AccessFaultKeepsRequestForGood, AccessFaultKeepsRequestAClock,
                         AccessFaultHoldsFdiForRdi,
                         AccessFaultShutsPathInStall, AccessFaultHoldsPathForEver,
                         AccessFaultDropsLaterDisabled,
                         AccessFaultLingersAfterBothAnswers,
                         AccessFaultHoldsAccessForEver, AccessFaultWaitsTooLong,
                         AccessFaultHoldsAccessUntilReset,
                         AccessFaultTakesNoAccessAfterReset,
                         AccessFaultKeepsFdiUp, AccessFaultKeepsLateFdiUp,
                         AccessFaultKeepsLateFdiInExit,
                         AccessFaultKeepsFdiUpInExit,
                         AccessFaultKeepsFdiUpAfterPass,
                         AccessFaultTakesSecondRoundTrip,
                         AccessFaultStallsFdiInLinkError, AccessFaultRequestsAfterStall,
                         AccessFaultMissesReadyAfterStall, AccessFaultMissesEarlyReady,
                         AccessFaultTakesReadyUnderStall, AccessFaultShutsReceiverLate,
                         AccessFaultWaitsForFifthSilence, AccessFaultWaitsForEverInSilence,
                         AccessFaultWaitsForEverAfterAnswer,
                         AccessFaultLingersBehindRdi,
                         AccessFaultLingersInTransmitStop,
                         AccessFaultKeepsOldRequest, AccessFaultKeepsNextLinkDown,
                         AccessFaultKeepsStalledLinkDown,
                         AccessFaultIgnoresLongerTime, AccessFaultReportsAgainEarly,
                         AccessFaultForgetsWaitAtWrite,
                         AccessFaultNeverAnswersLinkReset,
                         AccessFaultNeverAnswersLinkResetOfTraining,
                         AccessFaultAnswersLinkResetLate,
                         AccessFaultNeverAnswersDisable, AccessFaultAnswersLateWithoutWait,
                         AccessFaultAnswersLateAfterWait, AccessFaultKeepsReadyLow,
                         AccessFaultHidesLinkErrorOfTimeout} ||
           is_of_starts() || is_of_rdi_stall() || is_deaf_to_exits() ||
           is_endless() || is_of_sleep() ||
           is_of_time() || is_of_late_answers() ||
           is_in_tags();
  endfunction

  // Without a timeout of ours only the 8 ms of the remote remain as a limit
  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    if (fault == AccessFaultNeverAnswersLinkResetOfTraining) return 0;
    return super.choose_timeout(by_default);
  endfunction

  local function bit is_of_answers();
    return fault inside {[AccessFaultNeverAnswersLinkReset:AccessFaultNeverAnswersDisable]};
  endfunction

  // Remote's agent reports it, so a checker that misses it can't hide it
  local function string open_too_long();
    return fault == AccessFaultNeverAnswersDisable ? "disable_open_too_long"
                                          : "link_reset_open_too_long";
  endfunction

  local function bit is_deaf_to_exits();
    return fault inside {[AccessFaultIgnoresLateDisable:AccessFaultIgnoresNextLinkReset]};
  endfunction

  local function bit is_behind_linkerror();
    return fault inside {[AccessFaultLeavesLinkErrorAlone:AccessFaultRequestsInLinkError]};
  endfunction

  local function bit is_of_starts();
    return fault inside {[AccessFaultLosesStart:AccessFaultStartsUnasked]};
  endfunction

  local function bit is_of_rdi_stall();
    return fault inside {AccessFaultIgnoresRdiStall,
                         AccessFaultKeepsRdiStallAnswer};
  endfunction

  local function bit is_of_sleep();
    return fault inside {AccessFaultRefusesSleepEarly, AccessFaultRefusesSleepLate};
  endfunction

  virtual function void build_phase(uvm_phase phase);
    string name;
    void'($value$plusargs("error=%s", name));
    if (!enum_from_id #(access_fault_e)::find(name, fault))
      `uvm_fatal("error_name", {"unknown +error=", name})
    uvm_config_db #(access_fault_e)::set(this, "env.*", "fault", fault);
    if (is_behind_linkerror())
      fdi_protocol_driver::type_id::set_type_override(
          held_stall_protocol_driver::get_type());
    if (fault == AccessFaultDropsErrorAfterOpening)
      layer_lower_driver #(virtual rdi_if)::type_id::set_type_override(
          opening_error_driver::get_type());
    super.build_phase(phase);
    if (needs_twins())
      sideband_register_sequence::type_id::set_type_override(
          twin_request_sequence::get_type());
    if (!leaves_fault_out) replace_judge();
    if (needs_unasked_answers() || needs_broken_answers()) tolerate_remote();
    if (leaves_fault_out)
      uvm_top.set_timeout(TIME_LIMIT + ROUNDS_MOST * TIMEOUTS_A_ROUND *
                                       timeout_cycles * cfg.clock_period);
  endfunction

  // Remote breaks a rule with these faults, which its own monitor reports
  local function void tolerate_remote();
    remote_fault_catcher remote_fault =
        remote_fault_catcher::type_id::create("remote_fault");
    remote_fault.tolerated_ids = '{"sideband_link_completion_has_request",
                                   "sideband_link_completion_fits_request",
                                   "sideband_link_completion_echoes_request"};
    uvm_report_cb::add(null, remote_fault);
    cfg.remote_breaks_answers = 1;
  endfunction

  // Checker of the selected fault gets a wrong observation
  local function void replace_judge();
    if (is_of_mailbox())
      mailbox_checker::type_id::set_type_override(
          faulty_mailbox_checker::get_type());
    else if (is_of_spoiled_packets())
      spoiled_packet_checker::type_id::set_type_override(
          faulty_spoiled_checker::get_type());
    else if (is_of_messages())
      adapter_message_checker::type_id::set_type_override(
          faulty_message_checker::get_type());
    else if (is_of_hierarchy())
      link_hierarchy_checker::type_id::set_type_override(
          faulty_hierarchy_checker::get_type());
    else if (is_of_words())
      adapter_data_scoreboard::type_id::set_type_override(
          faulty_data_scoreboard::get_type());
    else if (is_of_training())
      training_pin_checker::type_id::set_type_override(
          faulty_training_checker::get_type());
    else if (is_of_software())
      sideband_link_checker::type_id::set_inst_override(
          faulty_software_checker::get_type(), "env.software_checker", this);
    else if (fault == AccessFaultAnswersNobodyAfterLoss)
      adapter_link_checker::type_id::set_type_override(
          faulty_link_checker::get_type());
    else if (is_of_priority())
      exit_priority_checker::type_id::set_type_override(
          faulty_priority_checker::get_type());
    else if (!is_on_pins())
      register_access_scoreboard::type_id::set_type_override(
          faulty_access_scoreboard::get_type());
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (is_of_silences()) leave_clock_to_sequence();
  endfunction

  // Their timeout changes in the middle of the run
  protected virtual function bit has_training_accesses();
    return !needs_short_times() && !needs_broken_answers();
  endfunction

  protected virtual function bit has_broken_requests();
    return !is_of_late_answers();
  endfunction

  // With a slow receive clock the second round trip takes far longer than all
  // other delays
  protected virtual function void draw_data_clocks(data_clock_plan clocks);
    super.draw_data_clocks(clocks);

    // Each control clock needs an edge of the data clock in it
    if (fault == AccessFaultDropsErrorAfterOpening)
      clocks.receive_period = clocks.clock_period /
                              $urandom_range(clocks.EDGES_MOST, 1);

    // With a transmit clock as fast as the control clock, the stall only begins
    // as our answer ends, and no word fits between the two
    if (fault == AccessFaultShutsPathBeforeStall) begin
      clocks.transmit_period =
          $urandom_range(95, 70) * clocks.clock_period / 100;
      clocks.receive_period =
          $urandom_range(95, 50) * clocks.clock_period / 100;
    end
    if (fault == AccessFaultSendsOldWordOnNextLink) clocks.keep_pace();
    if (fault == AccessFaultShutsReceiverLate) begin
      clocks.receive_period = clocks.SLOWEST_CLOCKS * clocks.clock_period;
      clocks.late_percent = clocks.ALWAYS;
    end

    // Checker counts data clocks, and its limit has to end before the link
    // fails for another reason
    if (fault == AccessFaultKeepsReadyLow)
      clocks.transmit_period = clocks.clock_period / clocks.EDGES_MOST;
    if (fault != AccessFaultTakesSecondRoundTrip) return;
    clocks.receive_period = clocks.SLOWEST_CLOCKS * clocks.clock_period;
    clocks.transmit_period = clocks.clock_period / clocks.EDGES_MOST;
  endfunction

  protected virtual function bit may_park_clock();
    return !(fault inside {AccessFaultDropsErrorAfterOpening, AccessFaultShutsReceiverLate});
  endfunction

  // These faults concern accesses that get no answer
  protected virtual function void configure();
    super.configure();
    if (needs_last_timeout() ||
        fault inside {AccessFaultSucceedsWithoutAnswer, AccessFaultGivesErrorEarly,
                      AccessFaultWaitsTooLong})
      cfg.m_remote_agent_cfg.silent_percent = SILENT_PERCENT;
    if (fault inside {AccessFaultKeepsRequestBack, AccessFaultGivesUpMailboxSoon,
                      AccessFaultGivesUpMailboxLate}) cfg.m_remote_agent_cfg.silent_percent = 100;
    if (is_of_late_answers()) cfg.m_remote_agent_cfg.silent_percent = 0;
    if (fault == AccessFaultMissesCreditInRequest)
      cfg.m_remote_agent_cfg.request_returns_credit = 1;
    if (fault == AccessFaultIgnoresStall) begin
      cfg.m_remote_agent_cfg.access_stalls.set_range(STALLS_LEAST, STALLS_MOST);
      cfg.m_remote_agent_cfg.stall_gap.set_range(
          timeout_cycles * STALL_LEAST_PERCENT / 100,
          timeout_cycles * STALL_MOST_PERCENT / 100);
    end
    if (fault == AccessFaultTakesLateStall) begin
      cfg.m_remote_agent_cfg.access_stalls.set_range(1, 1);
      cfg.m_remote_agent_cfg.response_delay.set_range(0, LATE_STALL_CLOCKS);
    end

    // Remote is silent on purpose
    if (is_of_time() || is_of_extended_time() ||
        fault inside {AccessFaultAnswersNobodyAfterLoss, AccessFaultHidesLinkErrorOfTimeout,
                      AccessFaultWaitsForEverInReset, AccessFaultBlamesLinkResetForExchange})
      cfg.m_remote_agent_cfg.remote_may_be_late = 1;
    if (fault inside {AccessFaultHidesOldExit, AccessFaultSendsOldWordOnNextLink})
      allow_close_stalls();
    if (fault == AccessFaultSendsOldWordOnNextLink) begin
      cfg.m_fdi_agent_cfg.valid_percent = 100;
      cfg.m_fdi_agent_cfg.gap_delay.set_range(0, 0);
    end
    if (fault == AccessFaultShutsPathBeforeStall || is_of_answered_path()) begin
      cfg.m_rdi_agent_cfg.sends_in_stall = 1;
      cfg.m_rdi_agent_cfg.valid_percent = 100;
      cfg.m_rdi_agent_cfg.gap_delay.set_range(0, 0);
      cfg.m_fdi_agent_cfg.acknowledge_delay.set_range(0, 0);
    end
    if (fault == AccessFaultDropsErrorAfterOpening) begin
      cfg.m_rdi_agent_cfg.transition_delay.set_range(0, 0);
      cfg.m_fdi_agent_cfg.acknowledge_delay.set_range(opening_error_driver::ANSWER_CLOCKS,
                                          opening_error_driver::ANSWER_CLOCKS);
    end
    adapter_pins_pkg::stopped_clock_clocks = cfg.stopped_clock_clocks();
    cfg.m_fdi_agent_cfg.sends_spoiled_packets = is_of_spoiled_packets();
    cfg.m_rdi_agent_cfg.sends_spoiled_packets = is_of_spoiled_packets() ||
                                    needs_forged_answers();
    cfg.m_rdi_agent_cfg.sends_any_destination = needs_forged_answers();
    if (fault == AccessFaultLosesAnswerAtLimit) begin
      cfg.m_remote_agent_cfg.silent_percent = 0;
      cfg.m_remote_agent_cfg.response_delay.set_range(0, LATE_STALL_CLOCKS);
    end
    if (fault == AccessFaultLosesAnswerInError) begin
      cfg.m_rdi_agent_cfg.transition_delay.set_range(EXIT_DELAY_LEAST, EXIT_DELAY_MOST);
      cfg.m_remote_agent_cfg.silent_percent = 0;
    end

    // New request in LinkError would end the fault before it can be detected
    if (fault inside {AccessFaultKeepsRequestForGood, AccessFaultKeepsRequestAClock})
      cfg.m_fdi_agent_cfg.request_delay.set_range(LATE_REQUEST, LATE_REQUEST);
    if (fault == AccessFaultRequestsAfterStall) begin
      cfg.m_rdi_agent_cfg.early_release_percent = 100;
      cfg.m_rdi_agent_cfg.transition_delay.set_range(0, 0);
      cfg.m_rdi_agent_cfg.linkreset_ends_itself_percent = 100;

      // With the clock already running and no minimum time, Reset follows soon
      cfg.m_rdi_agent_cfg.holds_clock_request = 1;
      cfg.m_rdi_agent_cfg.link_down_time = 0;
    end
    if (fault inside {AccessFaultAnswersLateWithoutWait, AccessFaultNeverAnswersDisable})
      cfg.m_rdi_agent_cfg.ready_percent = 100;

    // Word has to be waiting as the stall begins
    if (fault inside {AccessFaultAnswersLateAfterWait, AccessFaultKeepsReadyLow}) begin
      cfg.m_rdi_agent_cfg.ready_percent = SLOW_READY_PERCENT;
      cfg.m_fdi_agent_cfg.valid_percent = 100;
    end
    if (fault == AccessFaultMissesEarlyReady) begin
      cfg.m_rdi_agent_cfg.ready_once_percent = 100;
      cfg.m_rdi_agent_cfg.early_ready_percent = 100;
    end
    if (fault == AccessFaultTakesReadyUnderStall) begin
      cfg.m_rdi_agent_cfg.ready_after_stallack_most = READY_CLOCKS_MOST;
      cfg.m_rdi_agent_cfg.early_release_percent = 100;
      cfg.m_rdi_agent_cfg.early_release_gap.set_range(0, RELEASE_GAP_MOST);
    end

    // As in adapter_waiting_answer_test
    if (fault == AccessFaultAnswersBehindTraffic) begin
      cfg.m_rdi_agent_cfg.holds_clock_request = 0;
      cfg.m_rdi_agent_cfg.acknowledge_delay.set_range(0, 0);
    end
    if (needs_held_requests()) begin
      cfg.m_rdi_agent_cfg.transition_delay.set_range(ERROR_DELAY_LEAST, ERROR_DELAY_MOST);
      cfg.m_remote_agent_cfg.silent_percent = 0;
    end
    if (needs_lost_requests()) begin
      cfg.m_rdi_agent_cfg.transition_delay.set_range(0, 0);
      cfg.m_remote_agent_cfg.silent_percent = 0;
    end
  endfunction

  local function bit needs_twins();
    return fault inside {AccessFaultLosesAnswerBesideTwin, AccessFaultAnswersTwiceBesideTwin};
  endfunction

  local function bit needs_reset_bit();
    return fault inside {AccessFaultTakesLateAnswer, AccessFaultTakesResetBitForRequest,
                         AccessFaultSendsLongAfterReset};
  endfunction

  local function bit needs_open_tags();
    return needs_reset_bit() ||
           fault inside {AccessFaultTakesAnyStall, AccessFaultStartsOverInRetrain,
                         AccessFaultClearsTagsInLinkReset};
  endfunction

  local function bit needs_lost_requests();
    return fault inside {AccessFaultLosesLastAnswer, AccessFaultTakesAnswerOfLostLink,
                         AccessFaultGivesErrorAfterLoss, AccessFaultCountsCutAccess};
  endfunction

  local function bit needs_held_requests();
    return fault inside {[AccessFaultSendsInError:AccessFaultReportsHeldAccess]};
  endfunction

  local function bit needs_unasked_answers();
    return fault inside {AccessFaultTakesUnrequestedAnswer, AccessFaultDropsEarliestAnswer};
  endfunction

  local function bit needs_forged_answers();
    return fault inside {AccessFaultTakesForgedAnswer, AccessFaultGoesByDestination};
  endfunction

  local function bit needs_last_timeout();
    return fault inside {AccessFaultHidesReport, AccessFaultHidesLastTimeout, AccessFaultKeepsLink};
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    if (!leaves_fault_out && !is_on_pins() &&
        !$cast(hierarchy_checker, env.hierarchy_checker) &&
        !$cast(mailbox_judge, env.mailbox_judge) &&
        !$cast(spoiled_judge, env.spoiled_judge) &&
        !$cast(message_checker, env.message_checker) &&
        !$cast(data_scoreboard, env.data_scoreboard) &&
        !$cast(priority_judge, env.priority_judge) &&
        !$cast(training_checker, env.training_checker) &&
        !$cast(software_checker, env.software_checker) &&
        !$cast(link_checker, env.link_checker) &&
        !$cast(scoreboard, env.access_scoreboard))
      `uvm_fatal("no_fault", "no checker with a fault in the environment")
    if (link_checker != null &&
        !uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              link_checker.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the checker of the messages")
    if (is_endless() && !leaves_fault_out)
      env.m_adapter_register_agent.driver.timeout_cycles = 0;
    if (is_of_time() && !leaves_fault_out)
      env.m_adapter_register_agent.driver.timeout_cycles = wrong_timeout();
    if (needs_open_tags() || needs_lost_requests() || is_of_late_answers() ||
        fault inside {AccessFaultTakesAnswerOfResetAccess,
                      AccessFaultHoldsAccessUntilReset,
                      AccessFaultTakesNoAccessAfterReset})
      env.m_adapter_register_agent.driver.access_threshold = '1;
    if (fault == AccessFaultLosesAnswerAtLimit)
      env.m_adapter_register_agent.driver.access_threshold = 1;
    if (needs_last_timeout())
      env.m_adapter_register_agent.driver.access_threshold =
          $urandom_range(THRESHOLD_MOST, 1);
  endfunction

  local task tell_of_pass();
    forever @(posedge clock_reset_vif.clock)
      adapter_pins_pkg::passes_active = env.message_checker.is_passing_active();
  endtask

  local task tell_of_exit();
    forever @(posedge clock_reset_vif.clock)
      adapter_pins_pkg::exit_is_due = fault == AccessFaultWaitsForEverAfterAnswer
          ? env.message_checker.owes_answered_exit()
          : env.message_checker.exit_is_agreed() &&
            (is_of_answered_path() || env.message_checker.exit_is_due());
  endtask

  // Our own answer is enough for these
  local function bit is_of_answered_path();
    return fault inside {AccessFaultShutsPathInStall, AccessFaultHoldsPathForEver};
  endfunction

  local function bit is_of_silences();
    return fault inside {[AccessFaultWaitsForFifthSilence:
                          AccessFaultLingersInTransmitStop]};
  endfunction

  local function adapter_base_sequence create_lone_edges();
    adapter_lone_edge_sequence edges;
    if (!$cast(edges, create_open_request("adapter_lone_edge_sequence")))
      `uvm_fatal("cast", "expected the sequence of the lone edges")
    edges.only_answers = fault == AccessFaultWaitsForEverAfterAnswer;
    edges.only_follows = fault inside {AccessFaultLingersBehindRdi,
                                       AccessFaultLingersInTransmitStop};
    if (edges.only_follows)
      edges.stops_transmit_percent =
          fault == AccessFaultLingersInTransmitStop ? 100 : 0;
    return edges;
  endfunction

  local function adapter_base_sequence create_stalled_links();
    adapter_late_message_sequence links =
        adapter_late_message_sequence::type_id::create("stimulus");
    links.traffic = adapter_random_sequence::type_id::create("traffic");
    links.clock_reset_vif = clock_reset_vif;
    links.stalls_percent = 100;
    return links;
  endfunction

  local task tell_of_old_request();
    sideband_packet request = sideband_packet::type_id::create("request");
    request.location = SidebandLocationRdi;
    request.direction = SidebandDirectionFromRemote;
    request.set_message(SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
    adapter_pins_pkg::old_request_header = request.pack_header();
    forever @(posedge clock_reset_vif.clock)
      adapter_pins_pkg::has_old_request =
          env.next_link_judge.waits_for_next_link();
  endtask

  // Enough clocks to distinguish a report that stays high from a late one
  localparam int unsigned LONGER_BY_LEAST = 16;

  local function bit is_of_extended_time();
    return fault inside {AccessFaultIgnoresLongerTime, AccessFaultReportsAgainEarly,
                         AccessFaultForgetsWaitAtWrite};
  endfunction

  local function bit is_of_next_link();
    return fault inside {AccessFaultKeepsOldRequest, AccessFaultKeepsNextLinkDown,
                         AccessFaultKeepsStalledLinkDown};
  endfunction

  protected virtual function bit has_late_messages();
    return is_of_next_link();
  endfunction

  local task tell_of_asked_exit();
    forever @(posedge clock_reset_vif.clock) begin
      adapter_pins_pkg::owes_answer_to_exit =
          env.message_checker.owes_answer_to_exit();
      adapter_pins_pkg::awaits_exit_answer =
          env.message_checker.awaits_exit_answer();
    end
  endtask

  local task tell_of_late_answer();
    forever @(posedge clock_reset_vif.clock)
      adapter_pins_pkg::linkreset_answer_is_late =
          env.exit_answer_judge.is_overdue(StatusLinkReset);
  endtask

  local task tell_of_open_linkreset();
    adapter_pins_pkg::answer_limit_clocks =
        int'(cfg.handshake_timeout / cfg.clock_period);
    forever @(posedge clock_reset_vif.clock)
      adapter_pins_pkg::linkreset_age = int'(
          env.link_checker.age_of(SidebandMsgLinkMgmtAdapter0ReqLinkReset) /
          cfg.clock_period);
  endtask

  virtual task run_stimulus();
    start_remote();
    if (fault inside {AccessFaultAnswersLateWithoutWait, AccessFaultAnswersLateAfterWait})
      fork tell_of_open_linkreset(); join_none
    if (fault == AccessFaultAnswersLinkResetLate) fork tell_of_late_answer(); join_none
    if (fault == AccessFaultShutsReceiverLate || is_of_silences() ||
        is_of_answered_path())
      fork tell_of_exit(); join_none
    if (is_of_next_link()) fork tell_of_old_request(); join_none
    if (fault == AccessFaultKeepsFdiUpAfterPass) fork tell_of_pass(); join_none
    if (fault == AccessFaultLingersAfterBothAnswers)
      fork tell_of_asked_exit(); join_none
    if (fault inside {AccessFaultMissesReadyAfterStall, AccessFaultMissesEarlyReady,
                      AccessFaultSleepsAfterLinkLoss, AccessFaultIgnoresLateLinkReset}) begin
      run_sequence();

      // Only the end of the run shows the result
      return;
    end

    // Run ends as soon as the fault is caught
    repeat (ROUNDS_MOST) run_sequence();

    // Some faults need a rare moment
    repeat (ROUNDS_EXTRA) if (!was_injected()) run_sequence();
  endtask

  protected virtual function bit was_injected();
    if (mailbox_judge != null) return mailbox_judge.moments != 0;
    if (spoiled_judge != null) return spoiled_judge.moments != 0;
    if (message_checker != null) return message_checker.moments != 0;
    if (hierarchy_checker != null) return hierarchy_checker.moments != 0;
    if (data_scoreboard != null) return data_scoreboard.moments != 0;
    if (priority_judge != null) return priority_judge.moments != 0;
    if (software_checker != null) return software_checker.moments != 0;
    if (link_checker != null) return link_checker.moments != 0;
    if (training_checker != null) return training_checker.moments != 0;
    if (fault == AccessFaultRequestsAfterStall && !leaves_fault_out)
      return asked_in_reset != 0;
    if (fault == AccessFaultKeepsOldRequest && !leaves_fault_out)
      return adapter_pins_pkg::alone_exits != 0;
    if (fault inside {AccessFaultAnswersLateWithoutWait, AccessFaultAnswersLateAfterWait,
                      AccessFaultKeepsReadyLow} && !leaves_fault_out)
      return adapter_pins_pkg::kept_waiting != 0;
    if (fault == AccessFaultHidesLinkErrorOfTimeout && !leaves_fault_out)
      return adapter_pins_pkg::hidden_linkerrors != 0;
    if (is_of_late_answers() && !leaves_fault_out)
      return adapter_pins_pkg::spoiled_answers != 0;
    if (fault == AccessFaultMissesCreditInRequest && !leaves_fault_out)
      return adapter_pins_pkg::hidden_credits != 0;
    if (fault == AccessFaultBlamesLinkResetForExchange && !leaves_fault_out)
      return adapter_pins_pkg::wrong_reasons != 0;
    if (is_of_starts() && !leaves_fault_out)
      return adapter_pins_pkg::wrong_starts != 0;
    if (is_of_rdi_stall() && !leaves_fault_out)
      return adapter_pins_pkg::open_stalls != 0;
    if (is_deaf_to_exits() && !leaves_fault_out)
      return adapter_pins_pkg::ignored_requests != 0;
    if (is_of_extended_time() && !leaves_fault_out)
      return adapter_pins_pkg::spoiled_extensions != 0;
    if (is_of_answers() && !leaves_fault_out)
      return situation_log::times(open_too_long()) != 0;

    // Without the fault no checker was replaced
    if (is_on_pins() || leaves_fault_out) return 1;
    return scoreboard.moments != 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_remote_access_sequence stimulus;
    if (fault inside {AccessFaultKeepsAccessWithoutLink, AccessFaultHoldsAccessForEver})
      return create_mailbox_exits();
    if (fault == AccessFaultHoldsAccessUntilReset) return create_held_results();
    if (needs_lost_requests()) return create_lost_requests();
    if (fault == AccessFaultLosesAnswerInError) return create_error_answers();
    if (needs_held_requests()) return create_error_requests();
    if (needs_unasked_answers()) return create_unasked_answers();
    if (fault inside {AccessFaultSendsLongAfterReset, AccessFaultSendsWithdrawnRequest})
      return create_starved_accesses();
    if (needs_open_tags()) return create_open_tags();
    if (fault == AccessFaultMissesCreditInRequest) return create_credits_in_requests();
    if (fault inside {AccessFaultTakesAnswerOfResetAccess,
                      AccessFaultTakesNoAccessAfterReset})
      return create_late_answers();
    if (needs_forged_answers())
      return adapter_forged_answer_sequence::type_id::create("stimulus");
    if (needs_short_times()) return create_short_times();
    if (needs_broken_answers()) return create_broken_answers();
    if (is_of_late_answers()) return create_good_accesses();
    if (is_of_mailbox() || fault == AccessFaultWaitsTooLong)
      return adapter_mailbox_sequence::type_id::create("stimulus");
    if (fault == AccessFaultKeepsUnknownLink)
      return adapter_unknown_packet_sequence::type_id::create("stimulus");
    if (fault == AccessFaultKeepsLinkOfNobody)
      return adapter_undefined_sender_sequence::type_id::create("stimulus");
    if (fault inside {AccessFaultKeepsUndefinedLink, AccessFaultEndsLinkForNothing})
      return adapter_undefined_message_sequence::type_id::create("stimulus");
    if (is_of_spoiled_packets())
      return adapter_spoiled_packet_sequence::type_id::create("stimulus");
    if (fault == AccessFaultAnswersLateInRetrain)
      return adapter_refusal_sequence::type_id::create("stimulus");
    if (fault == AccessFaultStaysAfterAgreedExit) return create_exits_in_retrain();
    if (fault == AccessFaultWaitsForEverInReset) return create_stalled_request();
    if (is_endless()) return create_held_request();
    if (fault inside {AccessFaultGivesUpMailboxSoon, AccessFaultGivesUpMailboxLate})
      return adapter_mailbox_sequence::type_id::create("stimulus");
    if (is_of_time() || fault == AccessFaultBlamesLinkResetForExchange)
      return create_missing_answer();
    if (is_of_extended_time()) return create_extended_timeout();
    if (is_of_sleep())
      return adapter_both_sleep_sequence::type_id::create("stimulus");
    if (fault inside {AccessFaultHidesLoneError, AccessFaultHidesBadWord})
      return adapter_framing_error_sequence::type_id::create("stimulus");
    if (fault == AccessFaultDropsErrorAfterOpening)
      return adapter_opening_error_sequence::type_id::create("stimulus");
    if (fault == AccessFaultKeepsLateFdiUp)
      return create_open_request("adapter_late_active_sequence");
    if (fault == AccessFaultKeepsLateFdiInExit)
      return create_open_request("adapter_late_pass_sequence");
    if (fault inside {AccessFaultStopsAtLinkReset, AccessFaultShowsExitTwice})
      return adapter_both_exits_sequence::type_id::create("stimulus");
    if (fault == AccessFaultForgetsSeenDisabled)
      return create_open_request("adapter_withdrawn_disable_sequence");
    if (fault inside {AccessFaultForgetsRemoteDisabled, AccessFaultAnswersWithoutLink,
                      AccessFaultIgnoresLateDisable})
      return create_open_request("adapter_late_disable_sequence");
    if (fault == AccessFaultAnswersBehindTraffic) return create_untaken_requests();
    if (fault inside {AccessFaultIgnoresNextDisable, AccessFaultIgnoresNextLinkReset})
      return create_open_request("adapter_early_training_sequence");
    if (is_deaf_to_exits())
      return create_open_request("adapter_second_exit_sequence");
    if (fault == AccessFaultForgetsRemoteLinkReset)
      return create_open_request("adapter_silent_exit_sequence");
    if (is_of_answers() || fault == AccessFaultAnswersLateWithoutWait)
      return create_awaited_answers();
    if (is_behind_linkerror()) return create_failed_again();
    if (fault == AccessFaultLingersAfterRequest)
      return create_open_request("adapter_resting_exit_sequence");
    if (fault inside {AccessFaultKeepsFdiUpAfterPass,
                      AccessFaultEntersActiveTwice, AccessFaultAnswersActiveAgain})
      return create_open_request("adapter_passed_active_sequence");
    if (fault inside {AccessFaultRequestsInLostRetrain, AccessFaultEntersInLostRetrain,
                      AccessFaultHidesLinkErrorOfTimeout})
      return create_open_request("adapter_lost_retrain_sequence");
    if (fault == AccessFaultAnswersNobodyAfterLoss) return create_lost_presence();
    if (fault == AccessFaultSendsOldWordOnNextLink) return create_old_words();
    if (fault == AccessFaultShutsPathBeforeStall)
      return create_open_request("adapter_stalled_answer_sequence");
    if (is_of_answered_path())
      return create_open_request("adapter_last_words_sequence");
    if (fault inside {AccessFaultDropsLaterDisabled, AccessFaultLingersAfterBothAnswers})
      return create_open_request("adapter_overtaken_exit_sequence");
    if (fault inside {AccessFaultHoldsFdiForRdi, AccessFaultShutsReceiverLate})
      return create_open_request("adapter_led_exit_sequence");
    if (is_of_silences()) return create_lone_edges();
    if (fault == AccessFaultKeepsStalledLinkDown) return create_stalled_links();
    if (fault == AccessFaultLingersAfterAnswer)
      return create_open_request("adapter_old_exit_sequence");
    if (fault == AccessFaultTimesOutAfterAnswer)
      return create_open_request("adapter_exchange_exit_sequence");
    if (fault == AccessFaultRequestsTwiceForActive)
      return adapter_random_sequence::type_id::create("stimulus");
    if (fault == AccessFaultRequestsAfterStall) begin
      adapter_early_release_sequence releases =
          adapter_early_release_sequence::type_id::create("stimulus");
      releases.goes_to_linkreset = 1;
      return releases;
    end
    if (fault == AccessFaultMissesReadyAfterStall)
      return adapter_lone_stall_sequence::type_id::create("stimulus");
    if (fault == AccessFaultMissesEarlyReady)
      return adapter_short_ready_sequence::type_id::create("stimulus");
    if (fault == AccessFaultTakesReadyUnderStall)
      return adapter_stalled_ready_sequence::type_id::create("stimulus");
    if (fault inside {AccessFaultKeepsFdiUp, AccessFaultKeepsFdiUpInExit,
                      AccessFaultKeepsRequestForGood, AccessFaultKeepsRequestAClock,
                      AccessFaultTakesSecondRoundTrip,
                      AccessFaultStallsFdiInLinkError,
                      AccessFaultAnswersLateAfterWait, AccessFaultKeepsReadyLow} ||
        is_of_next_link() || is_of_starts() || is_of_rdi_stall())
      return adapter_random_sequence::type_id::create("stimulus");
    if (is_on_pins())
      return adapter_close_stalls_sequence::type_id::create("stimulus");

    // Only links that go down leave an old state behind or train again
    if (is_of_hierarchy() || is_of_words() || is_of_training() ||
        fault inside {AccessFaultAnswersOldRequest, AccessFaultDropsTrainingAccess})
      return adapter_random_sequence::type_id::create("stimulus");
    stimulus = adapter_remote_access_sequence::type_id::create("stimulus");
    stimulus.may_write = 1;
    stimulus.software_is_busy = 1;
    stimulus.software_is_busy.rand_mode(0);
    return stimulus;
  endfunction

  local function adapter_base_sequence create_open_request(string type_name);
    adapter_open_request_sequence stimulus;
    adapter_stalled_answer_sequence steps;
    adapter_lost_retrain_sequence retrains;
    adapter_last_words_sequence last_words;
    if (!$cast(stimulus, uvm_factory::get().create_object_by_name(
                   type_name, get_full_name(), "stimulus")))
      `uvm_fatal("stimulus", {"no steps named ", type_name})
    stimulus.timeout_cycles = timeout_cycles;
    stimulus.clock_period = cfg.clock_period;
    stimulus.clock_reset_vif = clock_reset_vif;

    // Otherwise these would wait forever for an edge between two of the others
    if ($cast(steps, stimulus))
      steps.keeps_step =
          cfg.data_clocks.keeps_step(cfg.data_clocks.transmit_period);
    if ($cast(last_words, stimulus))
      last_words.scoreboard = env.data_scoreboard;
    if ($cast(retrains, stimulus))
      retrains.waits_for_timeout = fault == AccessFaultHidesLinkErrorOfTimeout;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_untaken_requests();
    adapter_untaken_request_sequence stimulus =
        adapter_untaken_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_old_words();
    adapter_close_stalls_sequence stimulus =
        adapter_close_stalls_sequence::type_id::create("stimulus");
    stimulus.only_passes_active = 1;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_good_accesses();
    adapter_mailbox_sequence stimulus =
        adapter_mailbox_sequence::type_id::create("stimulus");
    if (!stimulus.randomize()) `uvm_fatal("randomize", "stimulus")
    stimulus.only_good_requests = 1;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_short_times();
    adapter_short_timeout_sequence stimulus =
        adapter_short_timeout_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.settings = env.m_adapter_register_agent.driver;
    stimulus.usual_time_every = USUAL_TIME_EVERY;
    stimulus.link_may_fail = fault == AccessFaultLosesAnswerAtLimit;
    stimulus.cfg = cfg;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_broken_answers();
    adapter_broken_answer_sequence stimulus =
        adapter_broken_answer_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_awaited_answers();
    adapter_awaited_answer_sequence stimulus;
    void'($cast(stimulus,
                create_open_request("adapter_awaited_answer_sequence")));
    stimulus.remote_timeout = cfg.answer_limit;
    stimulus.asks_before_active =
        fault == AccessFaultNeverAnswersLinkResetOfTraining;

    // Limit of the testbench has to end before the remote times out
    if (fault == AccessFaultAnswersLateWithoutWait)
      stimulus.remote_timeout += cfg.handshake_timeout;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_failed_again();
    adapter_failed_again_sequence stimulus;
    string name = fault == AccessFaultForgetsCrossedFailure
                      ? "adapter_crossed_failure_sequence"
                      : "adapter_failed_again_sequence";
    void'($cast(stimulus, create_open_request(name)));
    if (!$cast(stimulus.driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not replaced")
    return stimulus;
  endfunction

  local function adapter_base_sequence create_lost_presence();
    adapter_lost_presence_sequence stimulus =
        adapter_lost_presence_sequence::type_id::create("stimulus");
    stimulus.timeout = cfg.handshake_timeout;
    stimulus.clock_period = cfg.clock_period;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_mailbox_exits();
    adapter_mailbox_exit_sequence stimulus =
        adapter_mailbox_exit_sequence::type_id::create("stimulus");
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_held_results();
    adapter_held_result_sequence stimulus =
        adapter_held_result_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.cfg = cfg;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_lost_requests();
    adapter_lost_request_sequence stimulus =
        adapter_lost_request_sequence::type_id::create("stimulus");
    stimulus.timeout_cycles = timeout_cycles;
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction

  local function adapter_base_sequence create_unasked_answers();
    adapter_unasked_answer_sequence stimulus =
        adapter_unasked_answer_sequence::type_id::create("stimulus");
    stimulus.clock_period = cfg.clock_period;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_error_answers();
    adapter_error_answer_sequence stimulus =
        adapter_error_answer_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction

  local function adapter_base_sequence create_error_requests();
    adapter_error_request_sequence stimulus =
        adapter_error_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction

  local function adapter_base_sequence create_open_tags();
    adapter_open_tags_sequence stimulus =
        adapter_open_tags_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_late_answers();
    adapter_answer_after_reset_sequence stimulus =
        adapter_answer_after_reset_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.cfg = cfg;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_credits_in_requests();
    adapter_credit_in_request_sequence stimulus =
        adapter_credit_in_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_starved_accesses();
    adapter_starved_mailbox_sequence stimulus =
        adapter_starved_mailbox_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_exits_in_retrain();
    adapter_requests_sequence stimulus =
        adapter_requests_sequence::type_id::create("stimulus");
    stimulus.request = adapter_requests_sequence::RequestRemoteLeavesInRetrain;
    stimulus.request.rand_mode(0);
    return stimulus;
  endfunction

  local function adapter_base_sequence create_extended_timeout();
    adapter_extended_timeout_sequence stimulus =
        adapter_extended_timeout_sequence::type_id::create("stimulus");
    stimulus.timeout = cfg.handshake_timeout;
    stimulus.clock_period = cfg.clock_period;
    stimulus.cfg = cfg;
    stimulus.settings = env.m_adapter_register_agent.driver;
    stimulus.timeout_cycles = timeout_cycles;
    stimulus.withholds_response = 1;
    stimulus.is_never_endless = 1;
    stimulus.extension_least = LONGER_BY_LEAST;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_missing_answer();
    adapter_timeout_sequence stimulus =
        adapter_timeout_sequence::type_id::create("stimulus");
    stimulus.timeout = cfg.handshake_timeout;
    stimulus.clock_period = cfg.clock_period;
    stimulus.withholds_offer = fault inside {AccessFaultGivesUpOfferSoon,
                                             AccessFaultGivesUpOfferLate,
                                             AccessFaultBlamesLinkResetForExchange};
    stimulus.withholds_response = !stimulus.withholds_offer;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_stalled_request();
    adapter_stalled_request_sequence stimulus =
        adapter_stalled_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout = cfg.exchange_timeout;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_held_request();
    adapter_held_request_sequence stimulus =
        adapter_held_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout = cfg.handshake_timeout;
    stimulus.holds_offer = fault == AccessFaultWaitsForEverToOffer;
    stimulus.holds_request = fault == AccessFaultWaitsForEver;
    return stimulus;
  endfunction

  // Repeated request may delay a packet, but none may be lost
  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (fault != AccessFaultKeepsOldRequest) return;
    `uvm_info("words_late", $sformatf("%0d words arrived later than sent",
                                      words_late), UVM_LOW)
    if (words_left != 0 && !cfg.was_cut_short)
      `uvm_error("words_left", $sformatf("expected every word received, %s %0d",
                                         "actual words left", words_left))
    if (words_late == 0 && $test$plusargs("only_delays"))
      `uvm_error("not_tried", "expected words that come later, actual none")
  endfunction
endclass
