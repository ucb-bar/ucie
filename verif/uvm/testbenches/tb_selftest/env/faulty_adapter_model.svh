// One fault for each rule on the Adapter, in the order of the rules
typedef enum int {
  AdapterFaultAdvertisesEarly,
  AdapterFaultAdvertisesTwice,
  AdapterFaultAdvertisesRetry,
  AdapterFaultFinishesLikePcie,
  AdapterFaultShowsPresenceEarly,
  AdapterFaultReportsPassEarly,
  AdapterFaultHidesPass,
  AdapterFaultKeepsOldPass,
  AdapterFaultReportsGoodAsInvalid,
  AdapterFaultMindsReservedBits,
  AdapterFaultReportsInvalidTwice,
  AdapterFaultGivesUpAfterExchange,
  AdapterFaultGivesUpExchangeEarly,
  AdapterFaultGivesUpExchangeLate,
  AdapterFaultLeavesTimeoutByLinkReset,
  AdapterFaultKeepsFailedLink,
  AdapterFaultRequestsActiveInRetrain,
  AdapterFaultRequestsActiveBeforePresence,
  AdapterFaultRequestsActiveUnrequested,
  AdapterFaultAnswersActiveInRetrain,
  AdapterFaultAnswersBeforeReceiver,
  AdapterFaultEntersBeforeHandshake,
  AdapterFaultLeavesWithoutRemote,
  AdapterFaultRequestsExitUnrequested,
  AdapterFaultAgreesToSleep,
  AdapterFaultRefusesSleepEarly,
  AdapterFaultRefusesSleepLate,
  AdapterFaultAgreesToParity,
  AdapterFaultIgnoresParity,
  AdapterFaultSendsErrorMessage,
  AdapterFaultGivesUpWithoutWait,
  AdapterFaultGivesUpWaitEarly,
  AdapterFaultGivesUpWaitLate,
  AdapterFaultEntersWithoutRdi,
  AdapterFaultEntersAsRdiLeaves,
  AdapterFaultOffersWordInGap,
  AdapterFaultKeepsFdiStalled,
  AdapterFaultRetrainsFdiAlone,
  AdapterFaultHidesRetrain,
  AdapterFaultLeavesRetrainFirst,
  AdapterFaultErrsFdiAlone,
  AdapterFaultHidesLinkError,
  AdapterFaultLeavesLinkErrorFirst,
  AdapterFaultHidesRdiExit,
  AdapterFaultHidesFdiExit,
  AdapterFaultHidesLocalExit,
  AdapterFaultResetsRdiFirst,
  AdapterFaultLeavesInTraining,
  AdapterFaultMissesLinkErrorPulse,
  AdapterFaultRaisesLinkErrorUnrequested,
  AdapterFaultRetrainsUnrequested,
  AdapterFaultIgnoresRetrain,
  AdapterFaultChangesWordDown,
  AdapterFaultChangesWordUp,
  AdapterFaultHidesBadWord,
  AdapterFaultDropsWordsBeforeExit,
  AdapterFaultDropsWordsDown,
  AdapterFaultDropsWordsUp,
  AdapterFaultHidesMaximumSpeed,
  AdapterFaultHidesSpeed,
  AdapterFaultHidesWidth,
  AdapterFaultRequestsTwiceForActive,
  AdapterFaultForgetsQuestionInRetrain,
  AdapterFaultForgetsAnswerInRetrain,
  AdapterFaultRequestsAgainAfterRetrain,
  AdapterFaultCountsOldAnswer,
  AdapterFaultWaitsAnewInRetrain,
  AdapterFaultRequestsBehindOpenRequest,
  AdapterFaultForgetsSeenDisabled,
  AdapterFaultForgetsRemoteDisabled,
  AdapterFaultForgetsRemoteLinkReset,
  AdapterFaultWaitsOnAfterAgreement,
  AdapterFaultWaitsForPresence
} adapter_fault_e;

// Model with one fault, to show that the rule for it detects the fault
class faulty_adapter_model extends adapter_model;
  adapter_fault_e fault;

  `uvm_component_utils(faulty_adapter_model)

  // Faults that need no cause occur once in this many clocks on average, so
  // that the link makes progress before
  localparam int unsigned CLOCKS_BETWEEN_FAULTS = 300;
  localparam int unsigned WORDS_BETWEEN_FAULTS = 10;

  // Longer than the time that the rules allow for a decision to take effect
  localparam int unsigned SETTLED_CLOCKS = 10;

  localparam int unsigned CLOCKS_TO_SECOND_REPORT = 3;
  localparam int unsigned EARLY_DIVISOR = 2;
  localparam int unsigned LATE_FACTOR = 3;
  localparam int unsigned PM_LATENESS = 500;

  local logic [3:0] rdi_before;
  local int unsigned clocks_in_state;
  local bit has_used_link;
  local bit is_done;
  local bit had_passed;
  local int unsigned clocks_since_failure;

  // How often the fault changed the behavior of the Adapter. A run without such
  // a moment shows nothing about the checks
  int unsigned moments;
  local bit was_deviating;

  // Clocks since FDI was last allowed to enter each state. The new state
  // appears some clocks later
  local int unsigned clocks_since_right[state_status_e];
  local int unsigned clocks_since_rdi_active;
  local logic [3:0] fdi_before;
  local logic [3:0] request_before;

  // Words that were removed or changed, and that may still be detected
  local int unsigned words_withheld;
  local layer_flit words_hidden[$];

  // FDI went down and came back up while RDI stayed up
  local bit has_left_alone;
  local int unsigned link_error_clocks;

  // Whether the capabilities of the remote had a reserved bit set
  local bit heard_reserved_bits;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(adapter_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no adapter_fault_e named fault")
    case (fault)
      AdapterFaultGivesUpExchangeEarly:   exchange_percent /= EARLY_DIVISOR;
      AdapterFaultGivesUpExchangeLate:    exchange_percent *= LATE_FACTOR;
      AdapterFaultGivesUpWaitEarly:       handshake_percent /= EARLY_DIVISOR;
      AdapterFaultGivesUpWaitLate:        handshake_percent *= LATE_FACTOR;
      AdapterFaultCountsOldAnswer:        own.new_request_percent = 0;
      AdapterFaultForgetsAnswerInRetrain: own.keeps_sent_answer = 0;
      AdapterFaultRefusesSleepEarly:      bus_cfg.pm_response_delay.set_range(0, 0);
      AdapterFaultRefusesSleepLate:       bus_cfg.pm_response_delay.set_range(
          built.pm_answer + PM_LATENESS, built.pm_answer + PM_LATENESS);
      default: ;
    endcase
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (fault == AdapterFaultOffersWordInGap)
      rdi.driver.cfg.irdy_after_stall_percent = 0;
  endfunction

  protected virtual function void step();
    super.step();
    misreport_speed();
    if (rdi_status != rdi_before) begin
      clocks_in_state = 0;
      is_done = 0;
    end else clocks_in_state++;
    note_moves();
    forget_open_request();
    rdi_before = rdi_status;
    fdi_before = fdi_status;
    request_before = rdi.link.request;
    misreport();
    misspeak();
  endfunction

  local function void note_moment();
    moments++;
  endfunction

  // Each of these faults loses a part of a handshake that continues after the
  // Retrain
  protected virtual function void start_handshake_over();
    bit is_waiting = waited.exists(SidebandMsgLinkMgmtAdapter0ReqActive) &&
                     !waits_for_remote;
    if (fault == AdapterFaultForgetsQuestionInRetrain && own.was_asked()) begin
      own.forget_question();
      note_moment();
    end
    super.start_handshake_over();
    if (!is_waiting) return;
    case (fault)
      AdapterFaultRequestsAgainAfterRetrain: begin
        bus.sequencer.release_link_request(SidebandMsgLinkMgmtAdapter0ReqActive);
        note_moment();
      end
      AdapterFaultWaitsAnewInRetrain: begin
        waited[SidebandMsgLinkMgmtAdapter0ReqActive] = 0;
        note_moment();
      end
      AdapterFaultCountsOldAnswer, AdapterFaultForgetsAnswerInRetrain: note_moment();
      default: ;
    endcase
  endfunction

  // Drops the open request, as if the exit of FDI had ended it
  local function void forget_open_request();
    if (fault != AdapterFaultRequestsBehindOpenRequest || fdi_status != StatusLinkReset ||
        fdi_before == StatusLinkReset || !bus.sequencer.has_open_link_request(
            SidebandMsgLinkMgmtAdapter0ReqActive)) return;
    bus.sequencer.release_link_request(SidebandMsgLinkMgmtAdapter0ReqActive);
    note_moment();
  endfunction

  // Counts a moment if the exit would have changed the state of FDI. A
  // LinkReset requested during a training is only missing once that training
  // has failed
  protected virtual function bit owes_exit(link_depth_e depth);
    bit is_owed = super.owes_exit(depth);
    if (depth == LinkDepthDownByDisabled &&
        fault inside {AdapterFaultForgetsSeenDisabled, AdapterFaultForgetsRemoteDisabled})
      note_deviation(is_owed && is_link_down(rdi_status) &&
                     fdi_status == StatusLinkReset);
    else if (depth == LinkDepthDownByLinkReset && fault == AdapterFaultForgetsRemoteLinkReset)
      note_deviation(is_owed && rdi_status == StatusReset && !has_link &&
                     fdi_status == StatusReset);
    else return is_owed;
    return 0;
  endfunction

  protected virtual function void end_active_time();
    if (fault != AdapterFaultWaitsOnAfterAgreement) super.end_active_time();
    else note_deviation(waited.exists(SidebandMsgLinkMgmtAdapter0ReqActive));
  endfunction

  // Counts one moment for as long as a deviation lasts
  local function void note_deviation(bit is_wrong);
    if (is_wrong && !was_deviating) note_moment();
    was_deviating = is_wrong;
  endfunction

  // Value is wrong from the start of each run
  local function void misreport_speed();
    link_speed_s speed = fdi.driver.cfg.speed;
    case (fault)
      AdapterFaultHidesMaximumSpeed: speed.maximum = !speed.maximum;
      AdapterFaultHidesSpeed:        speed.mode++;
      AdapterFaultHidesWidth:        speed.width++;
      default:                       return;
    endcase
    fdi.driver.cfg.speed = speed;
    if (is_active(fdi_status) && !is_active(fdi_before)) note_moment();
  endfunction

  // With pl_trdy high the link continues, and the word is allowed
  local function bit is_offering_in_gap();
    layer_pins_s pins = rdi.driver.layer_vif.monitor_cb.pins;
    return rdi.link.has_stall_ended && pins.pl_state_sts === StatusActive &&
           pins.lp_valid === 1 && pins.pl_trdy !== 1;
  endfunction

  // For the faults that are visible in the state changes of FDI and RDI
  local function void note_moves();
    bit fdi_moved = fdi_status != fdi_before;
    bit rdi_left = rdi_status != rdi_before;
    bit asks_again = rdi.link.request == RequestActive &&
                     request_before == RequestNop;
    bit was_right = clocks_since_right[state_status_e'(fdi_status)] <=
                    ENTRY_CLOCKS;
    if (is_active(rdi_status)) clocks_since_rdi_active = 0;
    else clocks_since_rdi_active++;
    case (fault)
      AdapterFaultEntersBeforeHandshake, AdapterFaultLeavesWithoutRemote,
      AdapterFaultLeavesInTraining,
      AdapterFaultRetrainsFdiAlone, AdapterFaultErrsFdiAlone:
        if (fdi_moved && !was_right) note_moment();

      // First clocks after RDI has left don't count as a fault
      AdapterFaultEntersWithoutRdi:
        if (fdi_moved && is_active(fdi_status) && has_left_rdi_active())
          note_moment();
      AdapterFaultOffersWordInGap: if (is_offering_in_gap()) note_moment();
      AdapterFaultEntersAsRdiLeaves:
        if (fdi_moved && is_active(fdi_status) && rdi.link.has_stall_ended)
          note_moment();
      AdapterFaultLeavesRetrainFirst:
        if (asks_again && rdi_status == StatusRetrain &&
            is_active(fdi_status)) note_moment();
      AdapterFaultHidesLinkError:
        note_deviation(has_settled_in(StatusLinkError) &&
                       fdi_status != StatusLinkError);
      AdapterFaultLeavesLinkErrorFirst:
        if (asks_again && rdi_status == StatusLinkError &&
            fdi_status != StatusLinkError) note_moment();
      AdapterFaultHidesRdiExit:
        if (rdi_left && fdi_owes != LinkDepthUp && !is_link_down(rdi_status))
          note_moment();
      AdapterFaultDropsWordsBeforeExit: if (fdi_moved) begin
        if (fdi_status inside {StatusLinkReset, StatusDisabled} &&
            is_active(fdi_before) && words_withheld != 0) note_moment();
        if (!is_active(fdi_status)) words_withheld = 0;
      end
      default: ;
    endcase
  endfunction

  local function bit has_left_rdi_active();
    return clocks_since_rdi_active > crossing_clocks + 1;
  endfunction

  // Rarely, and only while the link is in use
  local function bit strikes();
    strikes = is_active(rdi_status) && is_active(fdi_status) && !gave_up &&
              $urandom_range(CLOCKS_BETWEEN_FAULTS) == 0;

    // These two faults only count once FDI has followed
    if (strikes && !(fault inside {AdapterFaultRetrainsFdiAlone, AdapterFaultErrsFdiAlone}))
      note_moment();
  endfunction

  // True once in each state of RDI
  local function bit is_first(bit condition);
    is_first = condition && !is_done;
    if (condition) is_done = 1;
  endfunction

  local function bit has_settled_in(logic [3:0] status);
    return rdi_status == status && clocks_in_state >= SETTLED_CLOCKS;
  endfunction

  local function void misreport();
    case (fault)
      AdapterFaultReportsPassEarly: begin
        reports.exchange_passed = is_active(rdi_status);
        note_deviation(is_active(rdi_status) && !own.is_agreed());
      end

      // Until the next exchange has passed, as if the old result had never been
      // cleared
      AdapterFaultKeepsOldPass: begin
        had_passed |= own.is_agreed();
        reports.exchange_passed = had_passed;
        note_deviation(had_passed && is_active(rdi_status) &&
                       !own.is_agreed());
      end
      AdapterFaultHidesPass: begin
        reports.exchange_passed = 0;
        note_deviation(own.is_agreed());
      end
      AdapterFaultReportsGoodAsInvalid: if (strikes()) reports.exchange_invalid = 1;
      AdapterFaultMindsReservedBits: if (heard_reserved_bits) begin
        reports.exchange_invalid = 1;
        heard_reserved_bits = 0;
        note_moment();
      end
      AdapterFaultReportsInvalidTwice: if (gave_up) report_again();
      AdapterFaultGivesUpAfterExchange:
        if (strikes()) report_timeout(AdapterTimeoutExchange, AdapterWaitedForActive);
      AdapterFaultRaisesLinkErrorUnrequested: if (strikes()) raise_link_error();
      AdapterFaultGivesUpWithoutWait:
        if (strikes()) report_timeout(AdapterTimeoutResponse, AdapterWaitedForLinkReset);
      default: ;
    endcase
  endfunction

  // Before the link goes down, because a new exchange may fail as well
  local function void report_again();
    clocks_since_failure++;
    if (clocks_since_failure == CLOCKS_TO_SECOND_REPORT) begin
      reports.exchange_invalid = 1;
      note_moment();
    end
    if (clocks_since_failure == SETTLED_CLOCKS) super.give_up();
  endfunction

  local function void misspeak();
    case (fault)
      AdapterFaultAdvertisesEarly:
        if (is_first(rdi_status == StatusReset && rdi.link.is_training))
          say(SidebandMsgAdvCapAdapter, own.capabilities);
      AdapterFaultAdvertisesTwice:
        if (is_first(own.is_agreed())) say(SidebandMsgAdvCapAdapter, own.capabilities);
      AdapterFaultAdvertisesRetry: begin
        own.capabilities.retry = 1;
        note_deviation(own.has_advertised());
      end
      AdapterFaultFinishesLikePcie:
        if (is_first(own.is_agreed())) say(SidebandMsgFinCapAdapter, own.capabilities);

      // Message may wait on the bus until RDI is in Active again. The
      // regular request then follows it, and
      // adapter_message_active_request_once fires as well
      AdapterFaultRequestsActiveInRetrain:
        if (is_first(has_settled_in(StatusRetrain)))
          say(SidebandMsgLinkMgmtAdapter0ReqActive);
      AdapterFaultRequestsActiveBeforePresence:
        own.set_wanted(own.is_agreed() && is_asked);
      AdapterFaultRequestsActiveUnrequested:
        own.set_wanted(is_present && is_active(rdi_status));
      AdapterFaultAnswersActiveInRetrain:
        if (is_first(has_settled_in(StatusRetrain)))
          say(SidebandMsgLinkMgmtAdapter0RspActive);
      AdapterFaultAnswersBeforeReceiver: own.set_receiver(1);
      AdapterFaultRequestsExitUnrequested:
        if (strikes())
          void'(own.request_exit(sideband_adapter_partner::ExitToLinkReset));
      AdapterFaultSendsErrorMessage: if (strikes()) say(SidebandMsgErrMsgCorrectable);
      AdapterFaultAgreesToParity, AdapterFaultIgnoresParity: speaker.answers_adapter = 0;
      default: ;
    endcase
  endfunction

  local function void say(sideband_msg_e message, bit [63:0] data = 0);
    sideband_message_sequence statement =
        sideband_message_sequence::type_id::create("statement");
    statement.message = message;
    statement.data = data;
    statement.waits_for_response = 0;

    // Moment of an error message is counted when it is decided
    if (fault != AdapterFaultSendsErrorMessage) note_moment();
    fork
      statement.start(bus.sequencer);
    join_none
  endfunction

  protected virtual function void hear(sideband_packet packet);
    note_message(packet);
    super.hear(packet);
    if (packet.direction == SidebandDirectionToRemote) return;
    if (packet.message == SidebandMsgAdvCapAdapter && !packet.is_stall()) begin
      adapter_capabilities_s capabilities = packet.data;
      heard_reserved_bits = capabilities.reserved != 0;
    end
    if (fault == AdapterFaultAgreesToSleep) begin
      if (packet.message == SidebandMsgLinkMgmtAdapter0ReqL1)
        say(SidebandMsgLinkMgmtAdapter0RspL1);
      if (packet.message == SidebandMsgLinkMgmtAdapter0ReqL2)
        say(SidebandMsgLinkMgmtAdapter0RspL2);
    end
    if (fault == AdapterFaultAgreesToParity && packet.message == SidebandMsgParityFeatureReq)
      say(SidebandMsgParityFeatureAck);

    // First request has its response, and a second one isn't allowed in
    // this entry
    if (fault == AdapterFaultRequestsTwiceForActive && is_active(rdi_status) &&
        packet.message == SidebandMsgLinkMgmtAdapter0RspActive &&
        !packet.is_stall() && waits_for_remote)
      say(SidebandMsgLinkMgmtAdapter0ReqActive);
  endfunction

  // Counts a message that was sent too early, or one that gets no correct
  // response
  local function void note_message(sideband_packet packet);
    bit is_request = packet.message == SidebandMsgLinkMgmtAdapter0ReqActive;
    case (fault)
      AdapterFaultRequestsActiveBeforePresence:
        if (packet.direction == SidebandDirectionToRemote && is_request && !is_present)
          note_moment();
      AdapterFaultRequestsActiveUnrequested:
        if (packet.direction == SidebandDirectionToRemote && is_request && !is_asked)
          note_moment();
      AdapterFaultAnswersBeforeReceiver:
        if (packet.direction == SidebandDirectionToRemote && !receiver_is_open &&
            packet.message == SidebandMsgLinkMgmtAdapter0RspActive) note_moment();
      AdapterFaultRefusesSleepEarly, AdapterFaultRefusesSleepLate:
        if (packet.message inside {SidebandMsgLinkMgmtAdapter0ReqL1,
                                   SidebandMsgLinkMgmtAdapter0ReqL2}) note_moment();
      AdapterFaultIgnoresParity:
        if (packet.message == SidebandMsgParityFeatureReq) note_moment();
      default: ;
    endcase
  endfunction

  local function void note_right_entries(layer_permission permission);
    state_status_e status = status.first();
    repeat (status.num()) begin
      if (permission.may_enter(status)) clocks_since_right[status] = 0;
      else clocks_since_right[status]++;
      status = status.next();
    end
  endfunction

  protected virtual function void give_up();
    if (fault inside {AdapterFaultGivesUpExchangeEarly, AdapterFaultGivesUpExchangeLate,
                      AdapterFaultGivesUpWaitEarly, AdapterFaultGivesUpWaitLate,
                      AdapterFaultLeavesTimeoutByLinkReset, AdapterFaultKeepsFailedLink})
      note_moment();
    case (fault)
      AdapterFaultLeavesTimeoutByLinkReset: begin
        gave_up = 1;
        give_rdi_goal(RequestLinkReset);
      end
      AdapterFaultReportsInvalidTwice: begin
        gave_up = 1;
        clocks_since_failure = 0;
      end
      AdapterFaultKeepsFailedLink: begin
        gave_up = 1;
        ask_for_retrain();
      end
      default: super.give_up();
    endcase
  endfunction

  protected virtual function void steer_fdi();
    layer_permission permission = fdi.driver.permission;
    if (fault == AdapterFaultHidesFdiExit) note_exit_alone();
    super.steer_fdi();
    note_right_entries(permission);
    case (fault)
      AdapterFaultShowsPresenceEarly: permission.shows_presence = is_active(rdi_status);
      AdapterFaultRequestsActiveBeforePresence: permission.shows_presence = 0;
      AdapterFaultEntersBeforeHandshake:
        permission.set_entry(StatusActive,
                             own.is_agreed() && is_active(rdi_status) &&
                             !rdi.link.is_leaving);
      AdapterFaultLeavesWithoutRemote: begin
        permission.set_entry(StatusLinkReset, 1);
        permission.set_entry(StatusDisabled, 1);
      end
      AdapterFaultLeavesInTraining: if (rdi_status == StatusReset) begin
        permission.set_entry(StatusLinkReset, 1);
        permission.set_entry(StatusDisabled, 1);
      end

      // Not in the clocks in which RDI leaves, because the speed may be the old
      // or the new one then
      AdapterFaultEntersWithoutRdi:
        if (rdi_status == StatusRetrain && has_left_rdi_active())
          permission.set_entry(StatusActive, 1);
      AdapterFaultEntersAsRdiLeaves:
        permission.set_entry(StatusActive,
                             own.is_in_active() && is_active(rdi_status) &&
                             (!rdi.link.is_leaving ||
                              rdi.link.has_stall_ended));
      AdapterFaultRetrainsFdiAlone: begin
        permission.set_entry(StatusRetrain, 1);
        if (strikes()) command_fdi(StatusRetrain);
      end
      AdapterFaultLeavesRetrainFirst: permission.set_entry(StatusRetrain, 0);
      AdapterFaultHidesRetrain: begin
        permission.set_entry(StatusRetrain, 0);
        if (is_first(has_settled_in(StatusRetrain)) && is_active(fdi_status))
        begin
          raise_link_error();
          note_moment();
        end
      end
      AdapterFaultErrsFdiAlone: begin
        permission.set_entry(StatusLinkError, 1);
        if (strikes()) command_fdi(StatusLinkError);
      end
      AdapterFaultHidesLinkError: permission.set_entry(StatusLinkError, 0);

      // In Reset the Adapter requests Active on RDI as usual, and nothing would
      // end the wait
      AdapterFaultLeavesLinkErrorFirst: begin
        if (is_active(fdi_status) || fdi_status == StatusRetrain)
          has_used_link = 1;
        else if (rdi_status != StatusLinkError) has_used_link = 0;

        // Protocol Layer that raised lp_linkerror itself holds it until FDI
        // is in LinkError
        if (has_used_link && !fdi.link.asks_linkerror)
          permission.set_entry(StatusLinkError, 0);
      end
      AdapterFaultHidesRdiExit:
        if (fdi_owes != LinkDepthUp && !(fdi.link.request inside {
                RequestLinkReset, RequestDisabled})) begin
          permission.set_entry(StatusLinkReset, 0);
          permission.set_entry(StatusDisabled, 0);
        end
      AdapterFaultHidesFdiExit: if (has_left_alone) begin
        permission.set_entry(StatusReset, 1);
        permission.set_entry(StatusActive, !rdi.link.is_leaving);
      end
      AdapterFaultHidesLocalExit:
        if (is_link_down(rdi_status)) permission.set_entry(StatusReset, 1);
      default: ;
    endcase
  endfunction

  // Exit that both dies agreed on must not take FDI down a second time
  local function void note_exit_alone();
    if (!is_active(rdi_status)) has_left_alone = 0;
    else if (link_depth(fdi_status) != LinkDepthUp) has_left_alone = 1;
    if (has_left_alone) exit_commanded = 1;
  endfunction

  protected virtual function bit holds_fdi_stall();
    if (fault != AdapterFaultKeepsFdiStalled) return super.holds_fdi_stall();
    if (rdi.link.has_stall_ended) note_moment();
    return moments != 0 || super.holds_fdi_stall();
  endfunction

  // Active is requested only for a link that is present, not to start a
  // link for the Protocol Layer
  protected virtual function bit may_ask_for_active();
    bit is_allowed = super.may_ask_for_active();
    if (fault != AdapterFaultWaitsForPresence || rdi_status != StatusReset ||
        rdi.link.is_present) return is_allowed;
    note_deviation(is_allowed);
    return 0;
  endfunction

  protected virtual function void steer_rdi();
    layer_permission permission = rdi.driver.permission;
    if (fault == AdapterFaultMissesLinkErrorPulse) wait_for_long_link_error();
    super.steer_rdi();
    if (fault == AdapterFaultLeavesRetrainFirst && rdi_status == StatusRetrain ||
        fault inside {AdapterFaultHidesLinkError, AdapterFaultLeavesLinkErrorFirst} &&
        has_settled_in(StatusLinkError) ||

        // FDI never left Active. If it requests an exit, nothing else requests
        // Active on RDI
        fault == AdapterFaultLeavesLinkErrorFirst && rdi_status == StatusReset &&
        is_active(fdi_status) ||
        fault == AdapterFaultHidesRdiExit &&
        rdi_status inside {StatusLinkReset, StatusDisabled})
      permission.asks_for_active = 1;
    if (fault == AdapterFaultResetsRdiFirst && strikes())
      super.give_rdi_goal(RequestLinkReset);
    if (fault == AdapterFaultRetrainsUnrequested && strikes())
      super.give_rdi_goal(RequestRetrain);
  endfunction

  // FDI never enters the state of the command, and the link still comes back up
  protected virtual function bit waits_for_fdi();
    return fault != AdapterFaultHidesRdiExit && super.waits_for_fdi();
  endfunction

  local function void wait_for_long_link_error();
    link_error_clocks = fdi.link.asks_linkerror ? link_error_clocks + 1 : 0;
    if (link_error_clocks == SETTLED_CLOCKS) link_error_asked = 1;
  endfunction

  protected virtual function void give_rdi_goal(state_request_e goal);
    if (fault == AdapterFaultHidesFdiExit && is_active(rdi_status) &&
        goal inside {RequestLinkReset, RequestDisabled}) begin
      note_deviation(1);
      return;
    end
    if (fault == AdapterFaultHidesFdiExit) note_deviation(0);
    if (fault == AdapterFaultHidesLocalExit && rdi_status == StatusReset &&
        goal inside {RequestLinkReset, RequestDisabled}) begin
      note_moment();
      return;
    end
    super.give_rdi_goal(goal);
  endfunction

  protected virtual function void ask_for_retrain();
    if (fault != AdapterFaultIgnoresRetrain) super.ask_for_retrain();
    else note_moment();
  endfunction

  virtual function void write_fdi(layer_event item);
    super.write_fdi(item);
    if (fault == AdapterFaultShowsPresenceEarly && item.kind == LayerEventPresenceChanged &&
        item.now.pl_inband_pres && !own.is_agreed()) note_moment();
    if (fault != AdapterFaultMissesLinkErrorPulse) return;
    if (item.kind == LayerEventLinkErrorRaised) note_moment();
    link_error_asked = 0;
  endfunction

  virtual function void write_fdi_word(layer_flit word);
    if (word.direction == LayerDirectionUpward) note_word_up(word);
    if (fault == AdapterFaultDropsWordsDown) begin
      if (word.direction == LayerDirectionDownward) note_moment();
      return;
    end
    super.write_fdi_word(fault == AdapterFaultChangesWordDown ? spoil(word) : word);
  endfunction

  virtual function void write_rdi_word(layer_flit word);
    bit is_owed = word.direction == LayerDirectionUpward && is_receiver_open();
    if (word.is_error_alone) begin
      super.write_rdi_word(word);
      return;
    end
    if (fault == AdapterFaultDropsWordsUp) begin
      if (is_owed) note_moment();
      return;
    end
    if (fault == AdapterFaultDropsWordsBeforeExit && exit_requested) begin
      // Words that arrive after both dies agreed may be lost
      if (is_owed && !word.has_error &&
          own.get_exit() == sideband_adapter_partner::ExitNone) words_withheld++;
      return;
    end
    if (fault == AdapterFaultHidesBadWord) begin
      if (is_owed && word.has_error) words_hidden.push_back(word);
      word = copy_of(word);
      word.has_error = 0;
    end
    super.write_rdi_word(fault == AdapterFaultChangesWordUp ? spoil(word) : word);
  endfunction

  // Hidden error has no effect before the word is on FDI
  local function void note_word_up(layer_flit word);
    foreach (words_hidden[i])
      if (words_hidden[i].data == word.data) begin
        words_hidden.delete(i);
        note_moment();
        return;
      end
  endfunction

  // Detected fault stops the run in the clock in which it appears. The
  // model's next step no longer runs, so this clock is evaluated here
  virtual function void extract_phase(uvm_phase phase);
    super.extract_phase(phase);
    rdi_status = rdi.link.status;
    fdi_status = fdi.link.status;
    note_moves();
    foreach (arrivals[i]) note_message(arrivals[i]);
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("fault", $sformatf("%s had its moment %0d times", fault.name(),
                                 moments), UVM_LOW)
  endfunction

  // Checkers refer to the same word object, so only a copy may be changed
  local function layer_flit copy_of(layer_flit word);
    layer_flit copy = layer_flit::type_id::create("copy");
    copy.direction = word.direction;
    copy.status = word.status;
    copy.has_error = word.has_error;
    copy.data = word.data;
    return copy;
  endfunction

  local function layer_flit spoil(layer_flit word);
    int unsigned position = $urandom_range(word.data.size() - 1);
    if ($urandom_range(WORDS_BETWEEN_FAULTS) != 0) return word;
    note_moment();
    spoil = copy_of(word);
    spoil.data[position] ^= 8'h1 << $urandom_range($bits(byte) - 1);
  endfunction
endclass
