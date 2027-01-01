typedef enum int {
  MailboxRequestSentOnce,
  MailboxRequestFitsMailbox,
  MailboxRequestLeavesWithCredit,
  MailboxUnknownBlockStillRequested,
  MailboxMalformedAccessRefused,
  MailboxResultFitsCompletion,
  MailboxResultCarriesData,
  MailboxResultCarriesHeader,
  MailboxPoisonedAnswerRefused,
  MailboxFailedAccessKeepsData,
  MailboxTimeoutIsUnsupported,
  MailboxTimeoutNotEarly,
  MailboxResultInTime,
  MailboxLostAccessesNotEarly,
  MailboxLostAccessesReported,
  MailboxLostAccessesShown,
  MailboxLateAnswerNotTaken,
  MailboxLostAccessesEndLink,
  MailboxLinkLossEndsAccess,
  MailboxUnrequestedAnswerDropped,
  MailboxForgedAnswerDropped,
  MailboxEarliestAnswerTaken,
  MailboxAnswerTakenByTag,
  MailboxAccessFinished,
  MailboxAccessWithoutLinkRefused,
  MailboxAnswerOutlastsLink,
  MailboxAnswerOutlastsError,
  MailboxCanceledAccessIsUnsupported,
  MailboxRequestHeldInError,
  MailboxWithdrawnRequestNotSent,
  MailboxHeldAccessEndsInTime,
  MailboxAnswerOfLostLinkDropped,
  MailboxLinkResetEndsAccess,
  MailboxResultStays,
  MailboxBrokenAnswerDropped
} mailbox_rule_e;

// Checks an access from the mailbox to the remote and its result
class mailbox_checker extends adapter_checker #(mailbox_rule_e);
  uvm_analysis_imp_started #(mailbox_access, mailbox_checker) started_imp;
  uvm_analysis_imp_finished #(mailbox_access, mailbox_checker) finished_imp;
  uvm_analysis_imp_forged #(sideband_packet, mailbox_checker) forged_imp;

  // Limit of the testbench that is only a guard. The spec has no time for it
  localparam int unsigned LINK_LOSS_CLOCKS = 8;

  local mailbox_access open;

  // Packets of the open access on RDI
  local sideband_packet request;
  local sideband_packet completion;

  // Accesses that timed out before their request left. The request may still be
  // sent once, and an answer to it belongs to none of the later accesses
  local mailbox_access unsent[$];

  // Part of them that was open at the end of the link. Their request may be
  // in flight at that moment
  local mailbox_access unsent_at_link_end[$];
  int unsigned withdrawn;

  // Access that ended with the link before its whole request was sent
  local mailbox_access lost_with_link;

  // Last access that the link reset by software ended before its request
  // was sent
  local mailbox_access cut_short;
  local realtime cut_short_since;

  // Same access after the link has gone down as well
  local mailbox_access cut_short_with_link;

  // Until then the request may be in flight or behind other packets
  local realtime may_leave_until;
  local bit is_late_tag[bit [4:0]];

  // Longest packet, for packets to the remote that follow each other without a
  // pause. A request may have to wait behind them even if its access has ended
  localparam int unsigned PACKET_BITS_MOST = 128;
  local realtime stretch_start;
  local realtime sent_until;
  local bit had_pause;

  // Software changed the timeout during the access, which may end at that
  // moment
  local bit time_was_changed;
  local bit has_other_time;
  local bit [TIMEOUT_BITS-1:0] usual_time;

  // Header log after the previous access
  local bit [63:0] last_header;

  local bit had_late_answer;

  // From the start of the access until its request left
  local stallable_wait unsent_wait;
  local bit has_left_late;

  local bit had_no_link;
  local realtime no_link_since;

  // RDI went down while the access was open without an answer
  local bit has_lost_link;
  local realtime link_lost_at;
  local logic [3:0] lost_to;
  local realtime longest_end;

  // Completion that began before the whole request was sent
  local sideband_packet unasked;
  local realtime requested_at;

  // Completion that fits the open request except for its source
  local sideband_packet forged;

  // Completion that doesn't repeat the fields of the request or doesn't have
  // the data for it. The spec doesn't define the result
  local sideband_packet broken;

  local realtime started_at;
  local stallable_wait present;

  // Reset of the controller arrived before the completion
  local bit is_cut_off;
  local realtime cut_off_at;

  // Reset of the controller arrived while the answer may still have been in
  // flight from RDI to the mailbox. Either result is correct then
  local bit answer_may_be_cut_off;

  // Accesses whose request hasn't left as software resets the link
  uvm_analysis_port #(mailbox_access) reset_port;

  // Access whose request left after two writes to the registers at the same
  // time
  uvm_analysis_port #(mailbox_access) order_port;

  // Software has reset the link while the access was open
  protected bit was_reset;
  local bit is_link_reset_on;
  local bit is_trigger_lost;

  // Request whose access was ended by such a reset keeps its tag until the
  // remote answers, which may be during a later access
  local bit is_reset_tag[bit [4:0]];
  local realtime reset_at;
  local realtime reset_before_start;

  // Time at which the completion was complete, and whether the link or the
  // controller had gone down before the design could use it
  local realtime completed_at;
  local bit completion_was_late;
  local bit completion_was_in_error;

  // Set from the LinkError request of the Adapter until RDI follows it
  local bit is_giving_up;

  // Consecutive timeouts. A timeout without a link or a credit may count or
  // not, and so may the timeouts of an earlier link
  local int unsigned sure_timeouts;
  local int unsigned possible_timeouts;

  // Answers at the end of the timeout where a timeout was correct as well
  local int unsigned uses_before_end;
  local int unsigned uses_in_error;

  // Link went down. The open access still belongs to the old link
  local bit counts_anew;

  // Effects of the last timeout may show before its result does
  local bit was_reported;
  local bit was_link_error_raised;
  local bit is_report_due;
  local bit is_link_error_due;
  local event limit_reached;

  local bit [3:0] threshold;

  covergroup answers with function sample(sideband_packet packet);
    option.per_instance = 1;
    option.comment = "completions taken by their tag";
    destination: coverpoint packet.destination;
    source: coverpoint packet.source {
      bins senders[] = {SidebandLayerAdapter, SidebandLayerPhy};
    }
  endgroup

  // "Receiving a completion with Stall encoding must reset the timeout"
  covergroup stalled_accesses with function sample(sideband_opcode_e opcode,
                                                   bit outlives_timeout,
                                                   bit is_answered);
    option.per_instance = 1;
    option.comment = "accesses whose answer was stalled first";
    forms: coverpoint opcode {
      bins kinds[] = {SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                      SidebandOpcodeCompletionWith64Data};
    }
    ends: coverpoint {is_answered, outlives_timeout} {
      bins in_time = {2'b10};
      bins after_more_than_a_timeout = {2'b11};
      bins never = {2'b01};
    }
    form_and_end: cross forms, ends;
  endgroup

  // Last Stall of the open access
  local bit was_stalled;
  local sideband_opcode_e stall_opcode;
  local int unsigned long_answers;
  local int unsigned timeouts_after_stall;

  // Timeouts that were due when the last Stall arrived
  local int unsigned late_stalls;
  localparam int unsigned RESULT_CLOCKS = 4;

  `uvm_component_utils(mailbox_checker)

  // "Unique for all outstanding requests that require a completion", and a
  // request that has timed out is still outstanding
  covergroup request_tags with function sample(bit is_passed_over,
                                               int unsigned others_open);
    option.per_instance = 1;
    option.comment = "tags of requests beside those still in use";
    passes_over: coverpoint is_passed_over;
    open_ones: coverpoint others_open {
      bins none = {0};
      bins some = {[1:15]};
      bins many = {[16:30]};
      bins all_but_this = {31};
    }
  endgroup

  covergroup old_answers with function sample(bit is_stall, bit has_other,
                                              bit all_in_use);
    option.per_instance = 1;
    option.comment = "answers to requests whose access is over";
    kinds: coverpoint is_stall;
    while_another_waits: coverpoint has_other;
    frees_the_only_tag: coverpoint all_in_use iff (!is_stall) {bins seen = {1};}
    both: cross kinds, while_another_waits;
  endgroup

  // Request that has waited for almost the whole timeout of its access leaves
  // in time or never. This samples how many clocks before the end it began to
  // leave
  covergroup last_moments with function sample(int clocks_left, bit has_left);
    option.per_instance = 1;
    option.comment = "requests that wait for a credit as the time runs out";
    leaves: coverpoint clocks_left iff (has_left) {
      bins ahead[] = {[1:6]};
      ignore_bins never_later = {[$:0]};
    }
    taken_back: coverpoint has_left { bins seen = {0}; }
  endgroup

  // "Capable of accumulating at least 4 credits", so more credits may count or
  // not
  localparam int unsigned CREDITS_LEAST = 4;
  local int unsigned credits = CREDITS_LEAST;

  localparam int CLOCKS_OF_INTEREST = 6;

  // Answer whose last beat arrives in the clocks around the end of the link
  // on RDI. That clock counts as 0
  localparam int CLOCKS_AROUND_END = 3;
  covergroup answers_at_end with function sample(int clocks_after_end,
                                                 state_status_e left_to);
    option.per_instance = 1;
    option.comment = "answers that end around the end of the link";
    distance: coverpoint clocks_after_end {
      bins clocks[] = {[-CLOCKS_AROUND_END:CLOCKS_AROUND_END]};
    }
    ends: coverpoint left_to {
      bins states[] = {StatusLinkError, StatusLinkReset, StatusDisabled};
    }
    last_clocks: coverpoint clocks_after_end { bins clocks[] = {[-2:-1]}; }
    each_way: cross last_clocks, ends;
  endgroup

  // Clocks between the end of the link and the timeout of an access
  covergroup timeouts_at_end with function sample(int clocks_left,
                                                  state_status_e left_to);
    option.per_instance = 1;
    option.comment = "accesses that the link ends as their time runs out";
    distance: coverpoint clocks_left { bins clocks[] = {[0:3]}; }
    ends: coverpoint left_to {
      bins states[] = {StatusLinkError, StatusLinkReset};
    }
    each_way: cross distance, ends;
  endgroup

  // Answer arrives after the Adapter has raised lp_linkerror, with RDI still
  // in Active
  covergroup answers_after_error with function sample(int clocks_after);
    option.per_instance = 1;
    option.comment = "answers between lp_linkerror and the end of the link";
    distance: coverpoint clocks_after {
      bins at_once = {0};
      bins soon[] = {[1:4]};
      bins later = {[5:14]};
      bins late = {[15:30]};
    }
  endgroup

  // First access on a new link, after an access that ended with the old link
  covergroup accesses_on_new_link with function sample(int clocks_in_active);
    option.per_instance = 1;
    option.comment = "trigger of software as RDI becomes active again";
    distance: coverpoint clocks_in_active { bins clocks[] = {[0:3]}; }
  endgroup

  // Software sets the trigger, or a request already waits for a credit, with
  // lp_linkerror high and RDI still in Active
  covergroup accesses_in_error with function sample(int clocks_after_error,
                                                    int clocks_held,
                                                    bit has_credit);
    option.per_instance = 1;
    option.comment = "requests that wait for the end of a link that failed";
    trigger: coverpoint clocks_after_error {
      bins ahead = {[$:-1]};
      bins clocks[] = {[0:3]};
      bins soon = {[4:49]};
      bins later = {[50:$]};
    }
    wait_in_active: coverpoint clocks_held {
      bins short_one = {[0:49]};
      bins long_one = {[50:199]};
      bins longest = {[200:$]};
    }
    credit: coverpoint has_credit;
    each_way: cross trigger, credit {
      ignore_bins needs_one = binsof(trigger) intersect {[0:$]} &&
                              binsof(credit) intersect {0};
    }
  endgroup

  local realtime link_down_at = -1s;
  local state_status_e link_left_to;
  local realtime link_up_at = -1s;
  local realtime link_error_at = -1s;

  // Time of the first lp_linkerror of a link that was up
  local realtime failed_at = -1s;
  local bit had_credit_at_error;
  local bit has_new_link;
  local bit has_lost_access;

  // Request had a credit, a tag and a ready PHY from the start of its wait
  local bit could_leave;

  // Time at which the request with each tag was sent, as an earlier packet
  // can't answer it
  local realtime open_tags[bit [4:0]];
  local bit [4:0] last_tag;
  localparam int unsigned TAGS = 32;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    answers = new();
    stalled_accesses = new();
    request_tags = new();
    old_answers = new();
    last_moments = new();
    answers_at_end = new();
    timeouts_at_end = new();
    answers_after_error = new();
    accesses_on_new_link = new();
    accesses_in_error = new();
    started_imp = new("started_imp", this);
    reset_port = new("reset_port", this);
    order_port = new("order_port", this);
    finished_imp = new("finished_imp", this);
    forged_imp = new("forged_imp", this);
  endfunction

  virtual function string rule_name(mailbox_rule_e rule);
    return rule.name();
  endfunction

  // Access may survive the end of the link, as the mailbox is one of the
  // registers
  virtual function void restart();
    if (link.registers_survived) note_link_loss();
    else begin
      open = null;
      last_header = 0;
      is_cut_off = 0;
    end
    forget_late_requests();
    sure_timeouts = 0;
    possible_timeouts = 0;
    is_report_due = 0;
    is_link_error_due = 0;
    is_giving_up = 0;
  endfunction

  virtual function void write_started(mailbox_access access);
    open = access;
    if (counts_anew) sure_timeouts = 0;
    counts_anew = 0;
    is_cut_off = 0;

    // Registers are held in reset then as well, but the pins of a mailbox
    // aren't
    is_trigger_lost = is_link_reset_on && access.is_at_registers;
    was_reset = is_trigger_lost;
    had_pause = 0;
    time_was_changed = has_other_time;
    request = null;
    completion = null;
    had_late_answer = 0;
    has_left_late = 0;
    was_reported = 0;
    was_link_error_raised = 0;
    has_lost_link = 0;
    answer_may_be_cut_off = 0;
    unasked = null;
    forged = null;
    broken = null;
    started_at = $realtime;
    reset_before_start = reset_at;
    if (is_trigger_lost) reset_at = started_at;
    had_no_link = is_link_down(link.rdi);
    no_link_since = $realtime;
    present = new();
    if (is_active(link.rdi) && access.offered_at >= link_up_at)
      sample_new_start();
    could_leave = !had_no_link && !is_giving_up && credits != 0 &&
                  open_tags.size() < TAGS && is_taking();
  endfunction

  local function void sample_new_start();
    if (has_new_link)
      accesses_on_new_link.sample($rtoi($floor(
          (open.offered_at - link_up_at) / cfg.clock_period + 0.5)));
    has_new_link = 0;
  endfunction

  local function bit is_taking();
    return !cfg.m_rdi_agent_cfg.withholds_credits && !cfg.m_rdi_agent_cfg.withholds_wake;
  endfunction

  local function void follow_credits(sideband_packet packet);
    if (packet.direction == SidebandDirectionToRemote) begin
      if (is_register_request(packet.opcode) && credits != 0) credits--;
      return;
    end
    if (packet.message == SidebandMsgNopCrd) credits += packet.message_info;
    else if (!is_message(packet.opcode)) credits += packet.credit_return;
    if (credits > CREDITS_LEAST) credits = CREDITS_LEAST;
  endfunction

  local function void follow_tags(sideband_packet packet);
    if (is_register_request(packet.opcode) && packet.direction == SidebandDirectionToRemote)
    begin
      bit [4:0] next = last_tag + 1;
      request_tags.sample(open_tags.size() != 0 && packet.tag != next &&
                          open_tags.exists(next), open_tags.size());

      // Link of the request has ended, and the tag with it
      if (!is_link_down(link.rdi)) open_tags[packet.tag] = $realtime;
      last_tag = packet.tag;
    end else if (is_completion(packet.opcode) &&
                 packet.direction == SidebandDirectionFromRemote &&
                 open_tags.exists(packet.tag) &&
                 packet.start_time > open_tags[packet.tag]) begin
      if (open != null && is_reset_tag.exists(packet.tag))
        situation_log::note("answer_after_reset_in_next_access");
      if (!packet.is_stall()) is_reset_tag.delete(packet.tag);
      if (open == null || request == null || packet.tag != request.tag) begin
        old_answers.sample(packet.is_stall(), open != null && request != null,
                           open_tags.size() == TAGS);
        had_late_answer |= !packet.is_stall();
      end
      if (!packet.is_stall()) open_tags.delete(packet.tag);
    end
  endfunction

  virtual function void note_message(sideband_packet packet);
    follow_tags(packet);
    follow_credits(packet);
    if (packet.direction == SidebandDirectionToRemote) follow_stretch(packet);
    if (is_register_request(packet.opcode) && packet.direction == SidebandDirectionToRemote)
      note_request(packet);
    follow_queue(packet);
    if (is_completion(packet.opcode) && packet.direction == SidebandDirectionFromRemote &&
        is_late_tag.exists(packet.tag)) begin
      had_late_answer = 1;
      if (!packet.is_stall()) is_late_tag.delete(packet.tag);
    end else if (is_completion(packet.opcode) &&
                 packet.direction == SidebandDirectionFromRemote &&
                 (request == null || packet.tag == request.tag &&
                                     packet.start_time <= requested_at)) begin
      unasked = packet;
    end else if (is_completion(packet.opcode) &&
                 packet.direction == SidebandDirectionFromRemote && request != null &&
                 packet.tag == request.tag) begin
      if (is_broken_answer(packet)) note_broken_answer(packet);

      // Remote has completed the request with the broken answer, so a
      // second answer with the tag matches no request
      else if (broken != null && !broken.is_stall()) return;
      else if (packet.is_stall()) begin
        present.note_stall();
        was_stalled = 1;
        stall_opcode = packet.opcode;
      end

      // Only the first completion ends the access
      else if (completion == null) begin
        completion = packet;
        completed_at = $realtime;
        completion_was_late = is_link_down(link.rdi);
        if (completion_was_late) sample_distance_to_end();
        completion_was_in_error = !completion_was_late &&
                                  link_error_at >= requested_at &&
                                  is_giving_up;
        if (completion_was_in_error)
          answers_after_error.sample($rtoi($floor(
              ($realtime - link_error_at) / cfg.clock_period + 0.5)));
      end
    end
  endfunction

  // Judged from RDI alone, whatever the mailbox does with it
  local function bit is_broken_answer(sideband_packet packet);
    return cfg.remote_breaks_answers &&
           (!packet.echoes(request) || !packet.has_data_for(request));
  endfunction

  local function void note_broken_answer(sideband_packet packet);
    if (completion != null) return;
    if (broken == null || broken.is_stall()) broken = packet;
    if (packet.is_stall()) situation_log::note("broken_stall");
    else if (!packet.echoes(request))
      situation_log::note("answer_with_other_byte_enables");
    else situation_log::note("answer_with_other_data");
    `uvm_info("broken_answer", $sformatf("%s to %s", packet.convert2string(),
                                         request.convert2string()), UVM_LOW)
  endfunction

  local function void sample_distance_to_end();
    answers_at_end.sample($rtoi($floor(
        (completed_at - link_down_at) / cfg.clock_period + 0.5)),
        link_left_to);
  endfunction

  // Mailbox passes a request to the single register in front of lp_cfg. A
  // request passed in the last clock before lp_linkerror shows one clock after
  // it. The spec has no rule for that, so this is a limit of the testbench
  localparam int unsigned HANDED_OVER_CLOCKS = 1;

  // Link that is about to go down gets no new access, as its result would be
  // unknown. This is our own rule. A request that has already begun continues
  local function bit is_held_by_error(realtime moment);
    return failed_at > link_up_at &&
           moment > failed_at + HANDED_OVER_CLOCKS * cfg.clock_period &&
           (link_down_at < failed_at || moment < link_down_at);
  endfunction

  // Request that was in the queue at the link reset by software still leaves,
  // as the Adapter removes nothing from its queue. It waits for the packets in
  // front of it, which takes longer on a narrow bus. The request was passed on
  // before the error if it had a credit at that moment and there was no free
  // clock since lp_linkerror. Every other request is held
  local function bit is_behind_packets_in_error(sideband_packet packet);
    mailbox_access owner = find_access(packet);
    return owner != null && owner inside {cut_short, cut_short_with_link} &&
           owner.offered_at <= failed_at && had_credit_at_error &&
           stretch_start <= failed_at + HANDED_OVER_CLOCKS * cfg.clock_period;
  endfunction

  local function mailbox_access find_access(sideband_packet packet);
    if (open != null && fits_mailbox(packet, open)) return open;
    if (cut_short != null && fits_mailbox(packet, cut_short)) return cut_short;
    if (cut_short_with_link != null &&
        fits_mailbox(packet, cut_short_with_link)) return cut_short_with_link;
    foreach (unsent[i]) if (fits_mailbox(packet, unsent[i])) return unsent[i];
    return null;
  endfunction

  // Access had time left as the link failed, or began after that
  protected function bit was_held_in_error();
    return request == null && completion == null && !was_reset &&
           !is_cut_off && !open.is_malformed() && failed_at > link_up_at &&
           (link_down_at < failed_at || link_down_at > started_at) &&
           (started_at >= failed_at || cfg.access_timeout == 0 ||
            present.elapsed(failed_at) < cfg.access_timeout);
  endfunction

  protected function realtime first_moment_in_error();
    realtime last_allowed = failed_at + HANDED_OVER_CLOCKS * cfg.clock_period;
    return (started_at > last_allowed ? started_at : last_allowed) +
           cfg.clock_period / 2;
  endfunction

  // Only the end of the link or the timeout of the access may end it. The
  // timeout doesn't count as one of the remote, as the remote never received
  // the request
  local function void judge_hold(mailbox_access access);
    if (!was_held_in_error()) return;
    `AGENT_CHECK_RULE(MailboxHeldAccessEndsInTime,
                link_down_at > failed_at && access.ended_at >= link_down_at ||
                cfg.access_timeout != 0 &&
                waited_for(access) >=
                cfg.earliest(cfg.access_timeout),
                ("expected RDI out of Active or %0t of waiting, %s %0t with %s",
                 cfg.earliest(cfg.access_timeout), "actual",
                 present.elapsed(access.ended_at), access.result_text()))
    `AGENT_CHECK_RULE(MailboxRequestHeldInError, 1, (""))
    accesses_in_error.sample(in_clocks(access.offered_at - failed_at),
                             in_clocks(link_down_at -
                                       (started_at > failed_at ? started_at
                                                               : failed_at)),
                             credits != 0);
  endfunction

  local function int in_clocks(realtime length);
    return $rtoi($floor(length / cfg.clock_period + 0.5));
  endfunction

  local function void note_request(sideband_packet packet);
    if (is_held_by_error(packet.start_time)) begin
      bit is_excused = is_behind_packets_in_error(packet);
      `AGENT_CHECK_RULE(MailboxRequestHeldInError, is_excused,
                  ("expected no request after lp_linkerror, actual %s",
                   packet.convert2string()))
      if (is_excused) situation_log::note("request_behind_packets_in_error");
    end
    if (has_gone_with_link(packet)) return;
    if (is_of_old_access(packet)) begin
      note_late_request(packet);
      return;
    end
    `AGENT_CHECK_RULE(MailboxRequestSentOnce,
                open != null && request == null && !is_cut_off,
                ("expected no request without a new mailbox access, actual %s",
                 packet.convert2string()))
    if (open == null) return;
    `AGENT_CHECK_RULE(MailboxRequestFitsMailbox,
                fits_mailbox(packet, open),
                ("expected %s, actual %s", open.convert2string(),
                 packet.convert2string()))
    if (open.other_orders.size() != 0) settle_order(packet);
    request = packet;
    requested_at = $realtime;
    was_stalled = 0;
    note_last_moment(present.elapsed(packet.start_time), 1);
    unsent_wait = present;

    // "Requests that expect a response have an 8ms timeout", and a request that
    // isn't completely sent doesn't expect one yet
    present = new(requested_at);
  endfunction

  local function void note_last_moment(realtime waited, bit has_left);
    int clocks = $floor((cfg.access_timeout - waited) / cfg.clock_period + 0.5);
    if (cfg.access_timeout == 0 || had_no_link || was_reset ||
        clocks > CLOCKS_OF_INTEREST) return;
    last_moments.sample(clocks, has_left);
    `uvm_info("last_moment", $sformatf("%0d clocks left, %s", clocks,
                                       has_left ? "the request leaves"
                                                : "it was taken back"), UVM_LOW)
  endfunction

  local function void follow_stretch(sideband_packet packet);
    note_pause(packet.start_time);
    if (packet.start_time > sent_until + cfg.crossing_time())
      stretch_start = packet.start_time;
    sent_until = $realtime;
  endfunction

  // Free clock allows the request of the open access to leave once it can be
  // in the queue, and until its timeout
  local function void note_pause(realtime pause_end);
    realtime chance = started_at + HANDED_OVER_CLOCKS * cfg.clock_period +
                      cfg.crossing_time();
    if (open == null || request != null) return;
    if (sent_until > chance) chance = sent_until;
    if (cfg.access_timeout != 0 && pause_end > started_at + cfg.access_timeout)
      pause_end = started_at + cfg.access_timeout;
    had_pause |= pause_end > chance + cfg.clock_period;
  endfunction

  protected function realtime first_moment_after_pause();
    return (sent_until > $realtime ? sent_until : $realtime) +
           cfg.crossing_time() + cfg.clock_period;
  endfunction

  // Adapter removes no request from its queue. So a request that a reset
  // ended may leave while packets follow each other without a pause, and not
  // after that
  local function void follow_queue(sideband_packet packet);
    if (cut_short != null && packet.direction == SidebandDirectionToRemote &&
        packet.start_time <= may_leave_until)
      may_leave_until = $realtime + cfg.crossing_time();
  endfunction

  // Removes the access from the list, so that a second request has no access
  // left
  local function bit is_of_old_access(sideband_packet packet);
    if (cut_short != null && fits_mailbox(packet, cut_short) &&
        packet.start_time <= may_leave_until) begin
      cut_short = null;

      // No access waits for the answer, which may arrive or be missing
      possible_timeouts++;
      sure_timeouts = 0;
      situation_log::note("request_leaves_after_reset");
      is_reset_tag[packet.tag] = 1;
      return 1;
    end
    if (open != null && request == null && fits_mailbox(packet, open))
      return 0;
    return is_withdrawn(packet, unsent);
  endfunction

  // Request of an access that timed out may still leave once, at once or
  // behind the packets that were there before it
  local function bit is_withdrawn(sideband_packet packet,
                                  ref mailbox_access accesses[$]);
    foreach (accesses[i])
      if (fits_mailbox(packet, accesses[i])) begin
        realtime latest_start = accesses[i].ended_at + cfg.crossing_time();
        `AGENT_CHECK_RULE(MailboxWithdrawnRequestNotSent,
                    packet.start_time <= latest_start ||
                    stretch_start <= latest_start,
                    ("expected no request for an access that is over, %s",
                     {"actual ", packet.convert2string()}))
        if (packet.start_time > latest_start)
          situation_log::note("withdrawn_request_behind_packets");
        accesses.delete(i);
        return 1;
      end
    return 0;
  endfunction

  // Request was in flight as the end of the link ended its access, so no
  // access waits for its answer on the next link. A request that begins after
  // that end is an error
  local function bit has_gone_with_link(sideband_packet packet);

    // Request that begins in the clock in which RDI changes can't react to
    // the change yet
    if (cut_short_with_link != null &&
        fits_mailbox(packet, cut_short_with_link) &&
        packet.start_time <= link_down_at &&
        packet.start_time <= may_leave_until) begin
      situation_log::note("reset_request_leaves_with_link");
      cut_short_with_link = null;
      return 1;
    end
    if (lost_with_link != null && fits_mailbox(packet, lost_with_link) &&
        packet.start_time < lost_with_link.ended_at) begin
      lost_with_link = null;
      return 1;
    end
    return packet.start_time <= link_down_at &&
           is_withdrawn(packet, unsent_at_link_end);
  endfunction

  local function void note_late_request(sideband_packet packet);
    is_late_tag[packet.tag] = 1;
    `uvm_info("late", packet.convert2string(), UVM_LOW)
  endfunction

  // Request left at the timeout or later, and the access didn't wait for it
  local function bit has_left_too_late(mailbox_access access);
    realtime needed = cfg.earliest(cfg.access_timeout);
    if (request == null || had_no_link) return 0;
    if (completion != null && completed_at < result_since(access)) return 0;
    return unsent_wait.elapsed(request.start_time) >= needed &&
           waited_for(access) < needed;
  endfunction

  // Access timed out without this request
  local function void part_from_late_request();
    has_left_late = 1;
    if (completion == null) note_late_request(request);
    request = null;
    completion = null;
    present = unsent_wait;
  endfunction

  local function void forget_late_requests();
    foreach (unsent[i]) `AGENT_CHECK_RULE(MailboxWithdrawnRequestNotSent, 1, (""))
    withdrawn += unsent.size();
    unsent_at_link_end = {unsent_at_link_end, unsent};
    unsent.delete();
    if (cut_short != null) cut_short_with_link = cut_short;
    cut_short = null;
    is_late_tag.delete();
    is_reset_tag.delete();
    open_tags.delete();
  endfunction

  local function bit fits_mailbox(sideband_packet packet,
                                  mailbox_access access);
    foreach (access.other_orders[i])
      if (is_request_of(packet, access.other_orders[i])) return 1;
    return is_request_of(packet, access);
  endfunction

  // Keeps the orders that agree with the request
  local function void settle_order(sideband_packet packet);
    mailbox_access allowed[$];
    foreach (open.other_orders[i])
      if (is_request_of(packet, open.other_orders[i]))
        allowed.push_back(open.other_orders[i]);
    if (!is_request_of(packet, open) && allowed.size() != 0)
      open.unpack_request(allowed[0].pack_request());
    open.other_orders = allowed;
    order_port.write(open);
  endfunction

  // Without a request only the result shows the order, as the Adapter refuses
  // some accesses without sending them
  local function void settle_unsent_order(mailbox_access access);
    bit is_refused = access.result.status === MailboxStatusUnsupported;
    if (access.is_refusable() == is_refused) return;
    foreach (access.other_orders[i])
      if (access.other_orders[i].is_refusable() == is_refused) begin
        access.unpack_request(access.other_orders[i].pack_request());
        return;
      end
  endfunction

  local function bit is_request_of(sideband_packet packet,
                                   mailbox_access access);
    return packet.opcode == access.opcode &&
           packet.address == access.address_sent() &&
           packet.byte_enable == access.byte_enable_sent() &&
           !packet.poison && has_right_data(packet, access);
  endfunction

  local function bit has_right_data(sideband_packet packet,
                                    mailbox_access access);
    if (is_register_read(packet.opcode)) return 1;
    if (is_64_bit_request(packet.opcode)) return packet.data == access.data;
    return packet.data[31:0] == access.data[31:0];
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (from == StatusReset && is_active(link.rdi)) begin
      credits = CREDITS_LEAST;
      link_up_at = $realtime;
      cut_short_with_link = null;
      unsent_at_link_end.delete();
      has_new_link = has_lost_access;
      has_lost_access = 0;

      // Both happened in the same clock, and this event was reported last
      if (open != null && open.offered_at >= link_up_at) sample_new_start();
    end

    // Link is up in Retrain, and the sideband works in it
    if (!is_link_down(link.rdi)) return;
    note_link_loss();
    if (!is_link_down(from)) begin
      link_down_at = $realtime;
      link_left_to = state_status_e'(link.rdi);
      if (completion != null) sample_distance_to_end();
      note_end_of_link();
    end
    forget_late_requests();
    is_giving_up = 0;
    is_link_error_due = 0;
    counts_anew = 1;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (late_stalls != 0)
      `uvm_info("late_stall", $sformatf("%0d times", late_stalls), UVM_LOW)
    if (long_answers + timeouts_after_stall != 0)
      `uvm_info("stalled", $sformatf(
          "%0d answers after more than a timeout, %0d timeouts after a Stall",
          long_answers, timeouts_after_stall), UVM_LOW)
    `uvm_info("rule_excused", $sformatf(
        "%s excused %0d", rule_id(MailboxAnswerOutlastsLink),
        uses_before_end), UVM_LOW)
    `uvm_info("rule_excused", $sformatf(
        "%s excused %0d", rule_id(MailboxAnswerOutlastsError),
        uses_in_error), UVM_LOW)
    `uvm_info("link_loss_delay",
              $sformatf("an access was open for up to %0.0f clocks after it",
                        longest_end / cfg.clock_period), UVM_LOW)
  endfunction

  // Software may accept the result long after the mailbox has it. A read of the
  // registers starts before it shows the result
  local function realtime result_since(mailbox_access access);
    return access.shown_at < access.ended_at ? access.shown_at
                                             : access.ended_at;
  endfunction

  // Half a clock before the limit, so that an edge at the limit is clearly on
  // one side. The request and its answer have the same delay to the monitor, so
  // no allowance is needed
  local function realtime full_time();
    return cfg.access_timeout == 0
               ? adapter_env_config::NEVER
               : cfg.access_timeout - cfg.clock_period / 2;
  endfunction

  // Mailbox shows the end of the time a few clocks later. Through the
  // registers software only knows the last read that found the access open
  local function realtime waited_for(mailbox_access access);
    realtime shown_within = RESULT_CLOCKS * cfg.clock_period;
    if (access.is_at_registers && access.last_seen_open > started_at)
      shown_within += result_since(access) - access.last_seen_open;
    return present.waited_for(full_time(), shown_within, result_since(access));
  endfunction

  // Link reset by software may end the access while its request is being
  // sent. That request expects no answer yet, and the monitor only reports it
  // once it is complete
  local function realtime latest_result(mailbox_access access);
    int unsigned request_bits =
        carries_data(access.opcode) ? PACKET_BITS_MOST : HEADER_BITS;
    realtime latest = cfg.latest(cfg.access_timeout);
    if (!was_reset || request != null) return latest;
    return latest +
           request_bits / cfg.m_rdi_agent_cfg.config_width * cfg.clock_period;
  endfunction

  // Stall within the tolerance of the timeout may still count
  local function realtime longest_wait(mailbox_access access);
    return present.longest_wait(cfg.latest(cfg.access_timeout),
                                access.shown_at);
  endfunction

  // Access has ended once the mailbox shows its result. No later event opens
  // it again, not even a Stall
  local function void judge_result_kept(mailbox_access access);
    if (access.is_at_registers || was_reset) return;
    `AGENT_CHECK_RULE(MailboxResultStays, !access.was_taken_back,
                ("expected the result to stay until taken, actual %s %s",
                 "taken back before", access.result_text()))
  endfunction

  local function realtime waited_for_answer();
    return present.waited_for(full_time(), RESULT_CLOCKS * cfg.clock_period,
                              completed_at);
  endfunction

  local function string answer_moment(mailbox_access access);
    return $sformatf(
        "%0.0f clocks after the time, %0.0f after the result, link %s",
        (waited_for_answer() - cfg.access_timeout) / cfg.clock_period,
        (completed_at - access.shown_at) / cfg.clock_period,
        completion_was_late ? "lost" : "up");
  endfunction

  local function void note_unused_answer(mailbox_access access);
    `uvm_info("answer_not_used", answer_moment(access), UVM_LOW)
  endfunction

  // Either result would be correct for it
  local function void note_answer_at_end(mailbox_access access);
    if (completed_at <= access.shown_at && !came_in_time())
      `uvm_info("answer_used_at_end", answer_moment(access), UVM_LOW)
  endfunction

  // Completion can't answer a request that isn't completely sent yet. So the
  // access continues until the real answer or its timeout
  local function void judge_unasked_answer(mailbox_access access);
    if (unasked == null || request == null || unasked.tag != request.tag ||
        had_no_link || was_reset || is_cut_off) return;
    `uvm_info("unasked_answer", $sformatf(
        "%0.0f clocks before the end of the request, %s with it",
        (requested_at - unasked.start_time) / cfg.clock_period,
        carries_data(unasked.opcode) ? "data" : "no data"), UVM_LOW)
    `AGENT_CHECK_RULE(MailboxUnrequestedAnswerDropped, completion != null ||
                waited_for(access) >=
                cfg.earliest(cfg.access_timeout),
                ("expected no end by %s before the request, actual %s",
                 unasked.convert2string(), access.result_text()))
  endfunction

  // Access continues, and ends like any other without an answer
  local function void judge_broken_answer(mailbox_access access);
    if (broken == null || completion != null || had_no_link || was_reset ||
        is_cut_off) return;
    `AGENT_CHECK_RULE(MailboxBrokenAnswerDropped,
                access.result.status !== MailboxStatusSuccess &&
                waited_for(access) >= cfg.earliest(cfg.access_timeout),
                ("expected no end by %s, actual %s after %0t",
                 broken.convert2string(), access.result_text(),
                 waited_for(access)))
  endfunction

  virtual function void write_forged(sideband_packet packet);
    if (open != null && request != null && completion == null &&
        packet.is_answer_of_nobody() && !packet.has_bad_parity() &&
        !packet.is_stall() && packet.tag == request.tag) forged = packet;
  endfunction

  // Access continues until the real answer or its timeout
  local function void judge_forged_answer(mailbox_access access);
    if (forged == null || had_no_link || was_reset || is_cut_off) return;
    `AGENT_CHECK_RULE(MailboxForgedAnswerDropped, completion != null ||
                waited_for(access) >=
                cfg.earliest(cfg.access_timeout),
                ("expected no end by %s from 0b%0b, actual %s",
                 forged.convert2string(), forged.source, access.result_text()))
  endfunction

  // First beat of the answer arrives in the clock after our last one
  local function void judge_earliest_answer(mailbox_access access);
    if (completion == null || was_reset || is_cut_off || had_no_link ||
        completion.start_time > requested_at + cfg.clock_period) return;
    `AGENT_CHECK_RULE(MailboxEarliestAnswerTaken, is_result_of_completion(access),
                ("expected the result of %s right behind the request, %s %s",
                 completion.convert2string(), "actual", access.result_text()))
    situation_log::note("answer_right_behind_request");
  endfunction

  // "Regardless of dstid field". A wait that ended first is judged elsewhere
  local function void judge_answer_by_tag(mailbox_access access);
    if (completion == null || was_reset || is_cut_off || had_no_link ||
        completion_was_late || completed_at > access.ended_at ||
        is_given_up_as_it_came(access)) return;
    answers.sample(completion);
    if (was_stalled) begin
      bit is_long = completed_at - requested_at > cfg.access_timeout;
      long_answers += is_long;
      stalled_accesses.sample(stall_opcode, is_long, 1);
    end
    if (completion.destination == (REMOTE_DESTINATION | SidebandLayerAdapter))
      return;
    `AGENT_CHECK_RULE(MailboxAnswerTakenByTag, is_result_of_completion(access),
                ("expected the result of one to 0b%0b, %s, actual %s",
                 completion.destination, completion.convert2string(),
                 access.result_text()))
    situation_log::note("answer_to_other_destination");
  endfunction

  // Access that starts in the clocks around the end may belong to the next
  // link
  local function void note_end_of_link();
    if (open == null || completion != null ||
        $realtime - started_at <= cfg.crossing_time()) return;
    has_lost_link = 1;
    link_lost_at = $realtime;
    lost_to = link.rdi;
  endfunction

  protected function bit came_in_time();
    return waited_for_answer() < full_time();
  endfunction

  protected function bit completion_is_at_end();
    return completion != null && !came_in_time() && !was_reset && !is_cut_off;
  endfunction

  protected function bit was_answered_before_end(mailbox_access access);
    return completion != null && !was_reset && !is_cut_off &&
           !completion_was_late && link_down_at >= completed_at &&
           link_down_at <= access.ended_at;
  endfunction

  protected function bit was_answered_in_error();
    return completion != null && completion_was_in_error && !was_reset &&
           !is_cut_off;
  endfunction

  protected function bit was_answered_after_end();
    return completion != null && !was_reset && !is_cut_off &&
           completion_was_late && has_lost_link;
  endfunction

  // Last of the consecutive timeouts takes the link down as well. An answer
  // that arrived at the end of that time may be too late, and judge_timeout()
  // then requires the timeout instead
  local function bit is_timeout_at_limit(mailbox_access access);
    return completion != null && !came_in_time() &&
           is_given_up_as_it_came(access);
  endfunction

  // The same with an answer that is complete only after the link has gone down.
  // If the link had gone down before the timeout, no timeout would have
  // occurred
  local function bit has_timed_out_before_end(mailbox_access access);
    return is_timeout_at_limit(access) && cfg.access_timeout != 0 &&
           present.elapsed(no_link_since) >= cfg.earliest(cfg.access_timeout);
  endfunction

  // Access that "is complete on the sideband bus" has the status of its
  // completion, even if the link ends right after it. An answer that is
  // complete only after the link has gone down matches no request any more
  local function void judge_answer_around_end(mailbox_access access);
    bit is_excused = is_timeout_at_limit(access);
    if (is_excused && was_answered_in_error()) uses_in_error++;
    if (is_excused && was_answered_before_end(access)) uses_before_end++;
    if (was_answered_in_error() && !is_excused)
      `AGENT_CHECK_RULE(MailboxAnswerOutlastsError,
                  access.result.status === expected_status(),
                  ("expected the result of %s from Active, actual %s",
                   completion.convert2string(), access.result_text()))
    if (was_answered_before_end(access) && !is_excused)
      `AGENT_CHECK_RULE(MailboxAnswerOutlastsLink,
                  access.result.status === expected_status(),
                  ("expected the result of %s from before the end, actual %s",
                   completion.convert2string(), access.result_text()))
    if (was_answered_after_end()) begin
      bit is_last_timeout = access.result.status === MailboxStatusAborted &&
                            has_timed_out_before_end(access);
      situation_log::note("answer_behind_lost_link");

      // judge_timeout() decides whether it can be the last one
      if (is_last_timeout) situation_log::note("answer_behind_last_timeout");
      `AGENT_CHECK_RULE(MailboxAnswerOfLostLinkDropped,
                  (access.result.status === MailboxStatusUnsupported ||
                   is_last_timeout) && keeps_header_log(access),
                  ("expected UR without %s, actual %s",
                   completion.convert2string(), access.result_text()))
    end
  endfunction

  // Neither die keeps a request after the end of its link, so the access has to
  // end whatever timeout software has set. This is our choice, as the spec only
  // has the timeout
  local function void judge_link_loss(mailbox_access access);
    realtime longest = link_lost_at + LINK_LOSS_CLOCKS * cfg.clock_period;
    if (access.last_seen_open - link_lost_at > longest_end)
      longest_end = access.last_seen_open - link_lost_at;
    `AGENT_CHECK_RULE(MailboxLinkLossEndsAccess, access.last_seen_open <= longest,
                ("expected the end within %0d clocks of %s on RDI, actual %0t",
                 LINK_LOSS_CLOCKS, status_name(lost_to),
                 access.last_seen_open - link_lost_at))
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (item.kind == LayerEventResetStarted && !is_cut_off && open != null &&
        completion == null &&
        present.elapsed() < cfg.earliest(cfg.access_timeout)) begin
      is_cut_off = 1;
      cut_off_at = $realtime;
    end
    if (item.kind == LayerEventResetStarted && completion != null &&
        $realtime - completed_at <= cfg.crossing_time())
      completion_was_late = 1;
    if (item.kind == LayerEventResetStarted && completion != null &&
        $realtime - completed_at <= RESULT_CLOCKS * cfg.clock_period)
      answer_may_be_cut_off = 1;
    if (item.kind != LayerEventLinkErrorRaised) return;

    // Both happened in the same clock, and this event was reported last
    if (open != null && completion != null && completed_at == $realtime &&
        is_active(link.rdi)) begin
      completion_was_in_error = 1;
      answers_after_error.sample(0);
    end
    was_link_error_raised = 1;
    is_giving_up = is_active(link.rdi);
    if (is_giving_up) could_leave = 0;
    link_error_at = $realtime;
    if (!is_link_down(link.rdi) && failed_at <= link_up_at) begin
      failed_at = $realtime;
      had_credit_at_error = credits != 0;
    end
    is_link_error_due = 0;
  endfunction

  // Software may read the result long after the end of the access
  protected function bit was_cut_off(mailbox_access access);
    return is_cut_off && access.ended_at > cut_off_at;
  endfunction

  local function bit was_answer_cut_off(mailbox_access access);
    return answer_may_be_cut_off && !is_result_of_completion(access);
  endfunction

  virtual function void write_finished(mailbox_access access);
    if (open == null) return;
    if (request == null) settle_unsent_order(access);
    judge_finished(access);
    last_header = access.result.header;
  endfunction

  // It is unknown how long this access had to wait
  local function void note_end_of_changed(mailbox_access access);
    possible_timeouts++;
    if (request == null) unsent.push_back(access);
    open = null;
  endfunction

  local function void judge_finished(mailbox_access access);
    if (time_was_changed) begin
      note_end_of_changed(access);
      return;
    end
    if (has_lost_link && !was_reset && !is_cut_off) judge_link_loss(access);
    if (request == null && link_down_at >= started_at) lost_with_link = access;
    if (has_lost_link) has_lost_access = 1;
    judge_answer_around_end(access);
    judge_hold(access);
    judge_unasked_answer(access);
    judge_forged_answer(access);
    judge_broken_answer(access);
    judge_earliest_answer(access);
    judge_answer_by_tag(access);
    if (has_left_too_late(access)) part_from_late_request();
    if (was_cut_off(access) || was_answer_cut_off(access)) begin
      if (!was_cut_off(access)) situation_log::note("answer_cut_off_by_reset");
      `AGENT_CHECK_RULE(MailboxAccessWithoutLinkRefused,
                  access.result.status === MailboxStatusUnsupported,
                  ("expected UR for an access that a reset ended, actual %s",
                   access.result_text()))
      open = null;
      return;
    end
    if (access.is_malformed()) begin
      judge_malformed(access);
      open = null;
      return;
    end
    if (!had_no_link && !was_reset && !access.is_for_known_block() &&
        !has_waited_in_vain(access)) begin
      judge_unknown_block(access);
      if (request == null) begin
        open = null;
        return;
      end
    end
    `AGENT_CHECK_RULE(MailboxResultInTime,
                longest_wait(access) <= latest_result(access),
                ("expected a result within %0t, actual after %0t",
                 latest_result(access), longest_wait(access)))
    judge_result_kept(access);
    if (was_reset) judge_link_reset(access);
    else if (completion == null || is_given_up_as_it_came(access)) begin
      if (completion != null) note_unused_answer(access);
      judge_timeout(access);
    end
    else begin
      sure_timeouts = 0;
      possible_timeouts = 0;
      note_answer_at_end(access);
      judge_result(access);
    end
    open = null;
  endfunction

  // Reset may clear the mailbox, which then reads as if it had never been
  // used. The reset may also arrive while software reads the result, or have no
  // effect at all
  local function void judge_link_reset(mailbox_access access);
    bit is_empty = access.result.status === mailbox_status_e'(0);
    bit is_unused = is_empty && access.result.data === 0 &&
                    access.result.header === 0;
    bit had_ended = access.ended_at <= reset_at;
    bit has_answer = completion != null &&
                     access.result.status === expected_status();
    if (is_trigger_lost) begin
      situation_log::note("trigger_lost_in_link_reset");
      `AGENT_CHECK_RULE(MailboxLinkResetEndsAccess, is_unused && request == null,
                  ("expected an unused mailbox and no request, actual %s, %s",
                   access.result_text(),
                   request == null ? "no request" : "a request"))
      return;
    end
    if (request == null && !has_left_late) begin
      cut_short = access;
      cut_short_since = started_at;
    end else if (completion != null) sure_timeouts = 0;
    else begin
      // Request that left at the timeout no longer belongs to the access, but
      // it was sent all the same
      if (request != null) is_reset_tag[request.tag] = 1;
      possible_timeouts++;

      // Remote may still answer it, and then the timeouts aren't
      // consecutive
      if (!had_ended) sure_timeouts = 0;
    end
    `AGENT_CHECK_RULE(MailboxLinkResetEndsAccess,
                access.result.status === MailboxStatusUnsupported || is_unused ||
                had_ended && is_empty || has_answer,
                ("expected UR or an unused mailbox after the reset, actual %s",
                 access.result_text()))
    if (has_answer && !is_empty && !had_ended) judge_result(access);
  endfunction

  // No request is sent for this access, so no answer of the remote can end it
  local function void judge_malformed(mailbox_access access);
    sure_timeouts = 0;
    `AGENT_CHECK_RULE(MailboxMalformedAccessRefused, request == null &&
                (access.result.status === MailboxStatusUnsupported || was_reset),
                ("expected UR and no request for %s, actual %s",
                 access.convert2string(), access.result_text()))
  endfunction

  // Without a credit from the remote no request can leave
  local function bit has_waited_in_vain(mailbox_access access);
    return request == null && present.elapsed(access.ended_at) >=
                              cfg.earliest(cfg.access_timeout);
  endfunction

  // Trigger "generates traffic on the sideband interface", whatever the
  // index contains. Only the remote can tell which blocks it has
  local function void judge_unknown_block(mailbox_access access);
    `AGENT_CHECK_RULE(MailboxUnknownBlockStillRequested, request != null,
                ("expected a request on RDI for %s, actual %s",
                 access.convert2string(), access.result_text()))
  endfunction

  // Completion may arrive at the timeout, at the end of the link or while
  // software still reads the result. An earlier completion has to be used. If
  // the result has the header of the completion, the completion was used
  local function bit is_given_up_as_it_came(mailbox_access access);
    bit has_its_header = completion.status != SidebandStatusSuccessfulCompletion &&
                         access.result.has_header === 1 &&
                         access.result.header === completion.data;
    return !has_its_header && access.result.status != MailboxStatusSuccess &&
           (completion_was_late || completed_at > access.shown_at ||
            !came_in_time());
  endfunction

  // "The completer can poison the data", and without data the bit has no
  // meaning
  local function bit is_poisoned();
    return completion.status == SidebandStatusSuccessfulCompletion && completion.poison &&
           carries_data(completion.opcode);
  endfunction

  // Failed access has no "data read from the destination", so the data that
  // software wrote stays in the registers. At the pins the result shows 0
  local function bit keeps_data(mailbox_access access);
    if (!access.is_at_registers) return access.result.data === 0;
    if (access.data_was_written) return 1;
    foreach (access.other_orders[i])
      if (access.other_orders[i].data != access.data) return 1;
    foreach (access.data_seen[i])
      if (access.data_seen[i] !== access.data) return 0;
    return 1;
  endfunction

  local function bit keeps_header_log(mailbox_access access);
    return access.result.has_header !== 1 || access.result.header === 0 ||
           access.result.header === last_header;
  endfunction

  // Header log doesn't apply to this kind of refusal
  local function void judge_poisoned(mailbox_access access);
    `AGENT_CHECK_RULE(MailboxPoisonedAnswerRefused,
                access.result.status === MailboxStatusUnsupported &&
                keeps_data(access) && keeps_header_log(access),
                ("expected UR, no data of it and no new header for %s, %s %s",
                 completion.convert2string(), "actual", access.result_text()))
  endfunction

  local function mailbox_status_e expected_status();
    if (is_poisoned()) return MailboxStatusUnsupported;
    case (completion.status)
      SidebandStatusSuccessfulCompletion: return MailboxStatusSuccess;
      SidebandStatusUnsupportedRequest:   return MailboxStatusUnsupported;
      default:                            return MailboxStatusAborted;
    endcase
  endfunction

  // Refusal that was lost ends the access with the same status, and only the
  // header is missing then
  local function bit is_result_of_completion(mailbox_access access);
    return access.result.status === expected_status() &&
           (completion.status == SidebandStatusSuccessfulCompletion ||
            completion.opcode != SidebandOpcodeCompletionWith64Data ||
            access.result.has_header === 1);
  endfunction

  local function void judge_result(mailbox_access access);
    if (is_poisoned()) begin
      judge_poisoned(access);
      return;
    end
    `AGENT_CHECK_RULE(MailboxResultFitsCompletion,
                access.result.status === expected_status(),
                ("expected the result of %s, actual %s",
                 completion.convert2string(), access.result_text()))
    if (completion.status != SidebandStatusSuccessfulCompletion && access.is_at_registers)
      `AGENT_CHECK_RULE(MailboxFailedAccessKeepsData, keeps_data(access),
                  ("expected software's 0x%0h to stay after %s, actual %s",
                   access.data, completion.convert2string(),
                   access.result_text()))
    if (completion.status == SidebandStatusSuccessfulCompletion) begin
      if (is_register_read(access.opcode))
        `AGENT_CHECK_RULE(MailboxResultCarriesData, has_data_of_completion(access),
                    ("expected the data of %s, actual %s",
                     completion.convert2string(), access.result_text()))
    end else if (completion.opcode == SidebandOpcodeCompletionWith64Data)
      `AGENT_CHECK_RULE(MailboxResultCarriesHeader, access.result.has_header === 1 &&
                  access.result.header === completion.data,
                  ("expected the header 0x%0h, actual %s", completion.data,
                   access.result_text()))
  endfunction

  local function bit has_data_of_completion(mailbox_access access);
    int unsigned bytes = is_64_bit_request(access.opcode) ? 8 : 4;
    for (int unsigned i = 0; i < bytes; i++)
      if (!has_byte_of_completion(access, i)) return 0;
    return 1;
  endfunction

  // "Accesses to mailbox are inherently non-atomic in nature", so a write of
  // the remote or the Protocol Layer may replace the data before software reads
  // it. A write that has ended before the completion can't
  local function bit has_byte_of_completion(mailbox_access access,
                                            int unsigned index);
    byte unsigned actual_byte = access.result.data[index * 8 +: 8];
    bit fits = access.result.data[index * 8 +: 8] ===
               completion.data[index * 8 +: 8];
    foreach (access.later_writes[i]) begin
      mailbox_data_write_s write = access.later_writes[i];
      if (write.is_high != (index >= 4) || !write.byte_enable[index % 4] ||
          write.ended_at <= completed_at) continue;

      // This write was the last one for certain
      if (write.started_at >= completed_at + cfg.crossing_time() &&
          write.ended_at <= access.read_at[index / 4]) fits = 0;
      fits |= actual_byte === write.data[(index % 4) * 8 +: 8];
    end
    return fits;
  endfunction

  // "For timeouts below the programmed threshold, a UR is returned", and after
  // them "an error is logged in the Sideband Mailbox Status". A request that
  // never left for lack of a credit counts as a timeout like any other
  local function void judge_timeout(mailbox_access access);
    bit is_sure = had_link_throughout() && !reads_like_timeout() &&
                  present.elapsed(access.ended_at) >=
                  cfg.earliest(cfg.access_timeout);
    if (was_cut_short()) begin
      judge_cut_short(access);
      return;
    end
    possible_timeouts++;
    if (is_sure) sure_timeouts++;

    // It may have been an answer, and then the timeouts aren't consecutive
    else if (reads_like_timeout()) sure_timeouts = 0;
    if (is_sure && was_stalled) begin
      timeouts_after_stall++;
      stalled_accesses.sample(stall_opcode, 1, 0);
    end
    if (request == null && !has_left_late && !had_no_link) begin
      unsent.push_back(access);
      note_last_moment(present.elapsed(access.ended_at), 0);
    end
    if (is_sure && !has_left_late && could_leave && is_taking())
      judge_chance_to_leave(access);
    if (had_late_answer)
      `AGENT_CHECK_RULE(MailboxLateAnswerNotTaken,
                  access.result.status !== MailboxStatusSuccess,
                  ("expected no use of the answer to an old request, actual %s",
                   access.result_text()))
    `AGENT_CHECK_RULE(MailboxTimeoutIsUnsupported,
                access.result.status === MailboxStatusUnsupported ||
                possible_timeouts >= threshold &&
                access.result.status === MailboxStatusAborted,
                ("expected UR without a completion, actual %s",
                 access.result_text()))
    if (!had_no_link) begin
      late_stalls += waited_for(access) !=
                     present.elapsed(result_since(access));
      `AGENT_CHECK_RULE(MailboxTimeoutNotEarly,
                  waited_for(access) >=
                  cfg.earliest(cfg.access_timeout),
                  ("expected at least %0t of waiting, actual %0t",
                   cfg.earliest(cfg.access_timeout), waited_for(access)))
    end

    // Any other error status is judged as MailboxTimeoutIsUnsupported. An
    // aborted status shows on its own that this was the last timeout
    if (is_sure && sure_timeouts >= threshold)
      `AGENT_CHECK_RULE(MailboxLostAccessesShown,
                  access.result.status === MailboxStatusAborted,
                  ("expected an error after %0d timeouts, actual %s",
                   threshold, access.result_text()))
    else if (access.result.status !== MailboxStatusAborted) return;
    if (!is_active(link.rdi)) begin
      if (was_link_error_raised) void'(evaluate(MailboxLostAccessesEndLink, 1));
      return;
    end
    is_report_due = cfg.has_report_pins && !was_reported;
    is_link_error_due = !was_link_error_raised;
    ->limit_reached;
  endfunction

  // Packets leave in order, so a credit alone isn't sufficient for a request to
  // leave
  local function void judge_chance_to_leave(mailbox_access access);

    // Packet that is still being sent hasn't been reported yet
    note_pause(access.ended_at - PACKET_BITS_MOST / cfg.m_rdi_agent_cfg.config_width *
                                 cfg.clock_period);
    if (request == null && !had_pause) begin
      situation_log::note("request_behind_packets");
      return;
    end
    `AGENT_CHECK_RULE(MailboxRequestLeavesWithCredit, request != null,
                ("expected a request on RDI for %s, actual none before %s",
                 access.convert2string(), access.result_text()))
  endfunction

  // Answer arrived at the end of the wait and also has the status UR.
  // Software can't tell the two apart
  local function bit reads_like_timeout();
    return completion != null && !completion_was_late &&
           expected_status() == MailboxStatusUnsupported;
  endfunction

  // Last timeout takes the link down itself, and software may see its
  // result much later. If the link goes down for another reason, the timeout
  // may not have occurred yet, as it may take longer within its tolerance
  local function bit had_link_throughout();
    if (!had_no_link) return 1;
    if (link_error_at <= no_link_since && present.elapsed(link_error_at) >=
        cfg.earliest(cfg.access_timeout)) return 1;
    return present.elapsed(no_link_since) >= cfg.latest(cfg.access_timeout);
  endfunction

  // Link was down at the timeout or went down in the same clock. So the
  // remote didn't have its full time, and no timeout has occurred
  protected function bit was_cut_short();
    if (completion != null || was_reset) return 0;
    if (was_held_in_error()) return 1;
    if (!had_no_link) return 0;
    return cfg.access_timeout == 0 ||
           present.elapsed(no_link_since) <
           cfg.access_timeout + 0.5 * cfg.clock_period;
  endfunction

  // Can't be the last allowed timeout, whichever of them count
  protected function bit is_early_timeout(mailbox_access access);
    return completion == null && !access.is_malformed() && !was_reset &&
           !is_cut_off && !was_cut_short() && !may_have_lost_too_many();
  endfunction

  local function void judge_cut_short(mailbox_access access);
    if (cfg.access_timeout != 0 && request != null)
      timeouts_at_end.sample($rtoi($floor(
          (cfg.access_timeout - present.elapsed(no_link_since)) /
          cfg.clock_period + 0.5)), link_left_to);
    if (had_late_answer)
      `AGENT_CHECK_RULE(MailboxLateAnswerNotTaken,
                  access.result.status !== MailboxStatusSuccess,
                  ("expected no use of the answer to an old request, actual %s",
                   access.result_text()))
    `AGENT_CHECK_RULE(MailboxCanceledAccessIsUnsupported,
                access.result.status === MailboxStatusUnsupported,
                ("expected UR and no timeout as the link went, actual %s",
                 access.result_text()))
  endfunction

  // Timeout has ended, and the result doesn't show yet
  local function bit is_open_too_long();
    return open != null && !was_cut_short() &&
           present.waited_for(cfg.earliest(cfg.access_timeout),
                              RESULT_CLOCKS * cfg.clock_period) >=
           cfg.earliest(cfg.access_timeout);
  endfunction

  local function void note_link_loss();
    if (!had_no_link) no_link_since = $realtime;
    had_no_link = 1;
  endfunction

  // Access that is still open may be the last missing timeout
  function bit may_have_lost_too_many();
    return possible_timeouts + is_open_too_long() +
           is_cut_short_too_long() >= threshold;
  endfunction

  // Time of a request continues after the link reset by software, also
  // while the request waits behind other packets. It counts for certain once
  // the request leaves
  local function bit is_cut_short_too_long();
    realtime longest_packet = PACKET_BITS_MOST / cfg.m_rdi_agent_cfg.config_width *
                              cfg.clock_period;
    return cut_short != null && cfg.access_timeout != 0 &&
           $realtime - cut_short_since >= cfg.earliest(cfg.access_timeout) &&
           $realtime <= may_leave_until + longest_packet;
  endfunction

  function bit has_lost_too_many();
    bit is_overdue = open != null && !was_cut_short() &&
                     present.elapsed() > cfg.latest(cfg.access_timeout);
    return possible_timeouts + is_overdue >= threshold;
  endfunction

  protected function bit is_waiting_to_leave();
    return open != null && request == null;
  endfunction

  protected virtual function void note_link_reset();
    mailbox_access waiting;
    was_reset = 1;
    reset_at = $realtime;
    may_leave_until = reset_at + cfg.crossing_time();
    if (!is_waiting_to_leave()) return;
    if (!$cast(waiting, open.clone())) `uvm_fatal("clone", "not an access")
    waiting.clocks_left = $rtoi((cfg.access_timeout - present.elapsed()) /
                                cfg.clock_period);
    reset_port.write(waiting);
  endfunction

  // This event comes after a trigger of the same clock, but the trigger depends
  // on the value of the reset in that clock
  local function void judge_trigger_in_same_clock();
    if (open == null || !open.is_at_registers || started_at != $realtime ||
        is_trigger_lost == is_link_reset_on) return;
    is_trigger_lost = is_link_reset_on;
    was_reset = is_link_reset_on;
    reset_at = is_link_reset_on ? started_at : reset_before_start;
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    threshold = item.settings.access_threshold;

    // Test that changes the timeout between two accesses reports it here as
    // well
    if (usual_time == 0 ||
        item.settings.timeout_cycles * cfg.clock_period == cfg.access_timeout)
      usual_time = item.settings.timeout_cycles;
    has_other_time = item.settings.timeout_cycles != usual_time;
    is_link_reset_on = item.settings.link_reset;
    judge_trigger_in_same_clock();
    if (has_other_time) time_was_changed = 1;
    if (item.settings.link_reset && !item.past_settings.link_reset &&
        open != null && !was_reset) note_link_reset();
    if (!item.reports.remote_access_timeout ||
        item.past_reports.remote_access_timeout) return;

    // Result of the last access may show shortly after the report
    `AGENT_CHECK_RULE(MailboxLostAccessesNotEarly,
                may_have_lost_too_many(),
                ("expected at least %0d consecutive timeouts, actual %0d",
                 threshold, possible_timeouts))
    was_reported = 1;
    is_report_due = 0;
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @limit_reached;
      #(cfg.reaction_time());
      if (cfg.has_report_pins)
        `AGENT_CHECK_RULE(MailboxLostAccessesReported, !is_report_due,
                    ("expected a report after %0d timeouts, actual none",
                     threshold))
      `AGENT_CHECK_RULE(MailboxLostAccessesEndLink, !is_link_error_due,
                  ("expected the link down after %0d timeouts, actual %s",
                   threshold, "still up"))
    end
  endtask

  protected virtual function void check_end();
    if (open != null && has_lost_link && !was_reset && !is_cut_off &&
        $realtime - link_lost_at > cfg.reaction_time())
      `AGENT_CHECK_RULE(MailboxLinkLossEndsAccess, 0,
                  ("expected the end with %s on RDI, actual still open for %s",
                   status_name(lost_to), open.convert2string()))
    `AGENT_CHECK_RULE(MailboxAccessFinished, open == null,
                ("expected a result for every access, actual none for %s",
                 open.convert2string()))
  endfunction
endclass
