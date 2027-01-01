// Checker of the mailbox with a planted fault. It receives accesses with one
// error, as if the design had made it
class faulty_mailbox_checker extends mailbox_checker;
  access_fault_e fault;

  // Number of times that the fault could be detected, and number of times that
  // it had no visible effect
  int unsigned moments;
  local int unsigned hidden_strikes;

  local bit has_gone_silent;
  local bit asks_unknown_block;
  local bit loses_link;
  local bit has_request;
  local bit is_earliest;
  local bit has_other_destination;
  local bit was_forged;
  local bit had_old_answer;
  local bit is_open_tag[bit [4:0]];
  local bit [4:0] last_tag;
  local realtime request_left_at;
  local bit was_reset_unsent;
  local adapter_register_event last_event;

  // Start time of the request, and time of an event that must not restart it
  local realtime began_at;
  local realtime disturbed_at;

  `uvm_component_utils(faulty_mailbox_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(access_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no fault set for this checker")
  endfunction

  virtual function void note_message(sideband_packet packet);
    bit is_request = is_register_request(packet.opcode) &&
                     packet.direction == SidebandDirectionToRemote;
    sideband_packet changed;
    if (has_gone_silent) return;
    if (!$cast(changed, packet.clone())) `uvm_fatal("clone", "not a packet")
    if (fault == AccessFaultGivesUpEarly && is_completion(packet.opcode)) return;

    // Each completion that is hidden here looks like a timeout. Four
    // consecutive ones end a link, so the fault tolerates the two rules about
    // lost accesses
    if (fault == AccessFaultTakesUnrequestedAnswer && is_completion(packet.opcode) &&
        packet.direction == SidebandDirectionFromRemote && has_request) begin
      moments++;
      return;
    end

    // End of the access then follows from an earlier answer
    if (fault == AccessFaultTakesForgedAnswer && was_forged &&
        is_completion(packet.opcode) && packet.direction == SidebandDirectionFromRemote) begin
      moments++;
      return;
    end
    note_old_answer(packet, is_request);
    has_request |= is_request;
    note_new_start(packet, is_request);
    if (is_request) request_left_at = $realtime;
    else if (is_completion(packet.opcode) && has_request &&
             packet.direction == SidebandDirectionFromRemote) begin
      is_earliest = packet.start_time <= request_left_at + cfg.clock_period;
      has_other_destination = packet.destination !=
                              (REMOTE_DESTINATION | SidebandLayerAdapter);
    end
    if (fault == AccessFaultChangesRequest && is_request) begin
      changed.byte_enable = ~packet.byte_enable;
      moments++;
    end
    if (fault == AccessFaultAcceptsPoisonedAnswer && carries_data(packet.opcode) &&
        is_completion(packet.opcode) && packet.direction == SidebandDirectionFromRemote &&
        packet.status == SidebandStatusSuccessfulCompletion) begin
      changed.poison = 1;
      moments++;
    end
    if (fault == AccessFaultIgnoresUnknownBlock && is_request &&
        asks_unknown_block) begin
      moments++;
      return;
    end

    // Access then ends like one that never got a credit
    if (fault == AccessFaultKeepsRequestBack && is_request) begin
      moments++;
      return;
    end
    super.note_message(changed);
    if (fault == AccessFaultSendsTwice && is_request) begin
      moments++;
      super.note_message(packet);
    end
  endfunction

  local function void note_new_start(sideband_packet packet, bit is_request);
    bit is_stall = is_completion(packet.opcode) && packet.is_stall() &&
                   packet.direction == SidebandDirectionFromRemote;
    if (is_request || is_stall && packet.tag == last_tag) begin
      began_at = $realtime;
      disturbed_at = 0;
    end else if (is_stall && fault == AccessFaultTakesAnyStall) disturbed_at = $realtime;
  endfunction

  // Its time started again, which only shows if the access then ends too late
  local function void end_later(mailbox_access access);
    realtime delay = disturbed_at - began_at;
    if (!has_request || disturbed_at == 0 || was_reset ||
        access.result.status == MailboxStatusSuccess || access.result.has_header ||
        access.shown_at + delay - began_at <= cfg.latest(cfg.access_timeout))
      return;
    access.ended_at += delay;
    access.shown_at += delay;
    moments++;
  endfunction

  local function void note_old_answer(sideband_packet packet, bit is_request);
    if (is_request) begin
      is_open_tag[packet.tag] = 1;
      last_tag = packet.tag;
    end else if (is_completion(packet.opcode) && !packet.is_stall() &&
                 packet.direction == SidebandDirectionFromRemote &&
                 is_open_tag.exists(packet.tag)) begin
      had_old_answer |= has_request && packet.tag != last_tag;
      is_open_tag.delete(packet.tag);
    end
  endfunction

  // Request of an access that has ended, too late to have been in flight or
  // behind other packets
  local function void send_late(mailbox_access access);
    send(access, first_moment_after_pause());
  endfunction

  local function void send(mailbox_access access, realtime start_time);
    sideband_packet request = sideband_packet::type_id::create("request");
    request.location = SidebandLocationRdi;
    request.direction = SidebandDirectionToRemote;
    request.opcode = access.opcode;
    request.address = access.address_sent();
    request.byte_enable = access.byte_enable_sent();
    request.data = access.data;
    request.start_time = start_time;
    moments++;
    super.note_message(request);
  endfunction

  virtual function void write_forged(sideband_packet packet);
    was_forged |= has_request && packet.is_answer_of_nobody() &&
                  !packet.is_stall();
    super.write_forged(packet);
  endfunction

  virtual function void write_started(mailbox_access access);
    if (has_gone_silent) return;
    if (fault == AccessFaultReportsEarly && last_event != null) report_early();
    has_request = 0;
    was_reset_unsent = 0;
    was_forged = 0;
    had_old_answer = 0;
    is_earliest = 0;
    has_other_destination = 0;
    asks_unknown_block = !access.is_for_known_block();
    super.write_started(access);
  endfunction

  protected virtual function void note_link_reset();
    was_reset_unsent = is_waiting_to_leave();
    super.note_link_reset();
  endfunction

  local function void report_early();
    adapter_register_event report =
        adapter_register_event::type_id::create("report");
    report.settings = last_event.settings;
    report.reports.remote_access_timeout = 1;
    moments++;
    super.note_register_event(report);
  endfunction

  virtual function void write_finished(mailbox_access access);
    mailbox_access changed;
    bit was_withdrawn = is_waiting_to_leave() && !was_reset &&
                        !is_link_down(link.rdi) && !access.is_malformed() &&
                        access.is_for_known_block();
    if (!$cast(changed, access.clone())) `uvm_fatal("clone", "not an access")
    if (fault == AccessFaultLosesResult) begin
      has_gone_silent = 1;
      moments = 1;
    end
    if (has_gone_silent) return;
    if (fault == AccessFaultAcceptsMalformed && access.is_malformed()) begin
      changed.result.status = MailboxStatusSuccess;
      moments++;
    end
    if (fault == AccessFaultKeepsAccessWithoutLink && loses_link) begin
      changed.last_seen_open = access.ended_at + cfg.reaction_time();
      moments++;
    end
    loses_link = 0;
    if (fault == AccessFaultSendsInError && was_held_in_error())
      send(access, first_moment_in_error());
    if (fault == AccessFaultEndsHeldAccess && was_held_in_error()) begin
      changed.ended_at = first_moment_in_error();
      moments++;
    end
    if (fault inside {AccessFaultTakesAnyStall, AccessFaultStartsOverInRetrain})
      end_later(changed);
    spoil_at_end(access, changed.result);
    if (!access.is_malformed()) spoil(changed.result, access.opcode);
    super.write_finished(changed);
    if (fault == AccessFaultSendsLongAfterReset && was_reset_unsent ||
        fault == AccessFaultSendsWithdrawnRequest && was_withdrawn) send_late(access);
  endfunction

  // Checker still has this access here
  local function void spoil_at_end(mailbox_access access,
                                   ref mailbox_result_s result);
    if (fault == AccessFaultLosesLastAnswer && was_answered_before_end(access) &&
        came_in_time() && result.status != MailboxStatusUnsupported) begin
      result.status = MailboxStatusUnsupported;
      result.has_header = 0;
      moments++;
    end
    if (fault == AccessFaultLosesAnswerInError && was_answered_in_error() &&
        came_in_time() && result.status != MailboxStatusUnsupported) begin
      result.status = MailboxStatusUnsupported;
      result.has_header = 0;
      moments++;
    end

    // As if the time had ended, but the link stays up
    if (fault == AccessFaultLosesAnswerAtLimit && completion_is_at_end() &&
        result.status == MailboxStatusSuccess) begin
      result.status = MailboxStatusAborted;
      result.has_header = 0;
      moments++;
    end
    if (fault == AccessFaultGivesErrorEarly && is_early_timeout(access)) begin
      result.status = MailboxStatusAborted;
      moments++;
    end
    if (fault == AccessFaultCountsCutAccess && !access.is_malformed() &&
        was_cut_short()) begin
      result.status = MailboxStatusAborted;
      moments++;
    end
    if (fault == AccessFaultCountsHeldAccess && was_held_in_error()) begin
      result.status = MailboxStatusAborted;
      moments++;
    end
    if (fault == AccessFaultReportsHeldAccess && was_held_in_error()) report_early();
    if (fault == AccessFaultGivesErrorAfterLoss && was_answered_after_end() &&
        !may_have_lost_too_many()) begin
      result.status = MailboxStatusAborted;
      moments++;
    end
    if (fault == AccessFaultTakesAnswerOfLostLink && was_answered_after_end())
    begin
      result.status = MailboxStatusSuccess;
      moments++;
    end
  endfunction

  // Without a header a refusal looks the same as a missing answer
  local function void drop_answer(ref mailbox_result_s result);
    if (result.status == MailboxStatusUnsupported && !result.has_header)
      hidden_strikes++;
    else moments++;
    result.status = MailboxStatusUnsupported;
    result.has_header = 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("strikes", $sformatf("fault struck %0d times, %0d of them %s",
                                   moments + hidden_strikes, moments,
                                   "visible"), UVM_LOW)
  endfunction

  local function void spoil(ref mailbox_result_s result,
                            input sideband_opcode_e opcode);
    bit is_success = result.status == MailboxStatusSuccess;
    case (fault)
      AccessFaultChangesStatus: if (is_success) begin
        result.status = MailboxStatusAborted;
        moments++;
      end
      AccessFaultChangesData: if (is_success && is_register_read(opcode)) begin
        result.data ^= 1;
        moments++;
      end
      AccessFaultChangesHeader: if (result.has_header) begin
        result.header ^= 1;
        moments++;
      end
      AccessFaultSucceedsWithoutAnswer: if (!is_success && !result.has_header) begin
        result.status = MailboxStatusSuccess;
        moments++;
      end
      AccessFaultHidesLastTimeout:
        if (result.status == MailboxStatusAborted && !result.has_header) begin
          result.status = MailboxStatusUnsupported;
          moments++;
        end
      AccessFaultDropsEarliestAnswer: if (is_earliest) drop_answer(result);
      AccessFaultGoesByDestination: if (has_other_destination) drop_answer(result);
      AccessFaultGivesUpEarly: begin
        result.status = MailboxStatusUnsupported;
        result.has_header = 0;
        moments++;
      end
      AccessFaultTakesLateAnswer:
        if (had_old_answer && !is_success && !result.has_header) begin
          result.status = MailboxStatusSuccess;
          moments++;
        end
      default: ;
    endcase
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    adapter_register_event changed =
        adapter_register_event::type_id::create("changed");
    last_event = item;
    changed.settings = item.settings;
    changed.past_settings = item.past_settings;
    changed.reports = item.reports;
    changed.past_reports = item.past_reports;
    if (fault == AccessFaultHidesReport && item.reports.remote_access_timeout) begin
      changed.reports.remote_access_timeout = 0;
      moments++;
    end
    super.note_register_event(changed);
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (fault == AccessFaultKeepsLink && item.kind == LayerEventLinkErrorRaised) begin
      moments++;
      return;
    end
    super.note_rdi_event(item);
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    loses_link = is_link_down(link.rdi) && !is_link_down(from);
    if (fault == AccessFaultStartsOverInRetrain && link.rdi == StatusRetrain)
      disturbed_at = $realtime;
    if (fault != AccessFaultKeepsLink) super.note_rdi_change(from, item);
  endfunction
endclass
