typedef enum int {
  RegisterAccessCompleted,
  RegisterAccessLocalCompletionHasRequest,
  RegisterAccessRemoteCompletionHasRequest,
  RegisterAccessTargetAccessHasRequest,
  RegisterAccessTargetSenderNamed,
  RegisterAccessAnswerComesFromRegisters,
  RegisterAccessProtocolAccessAnswered,
  RegisterAccessAnswerPassedOn,
  RegisterAccessPoisonRefused,
  RegisterAccessBrokenRequestRefused,
  RegisterAccessUndefinedDestinationRefused,
  RegisterAccessReservedLocatorRefused,
  RegisterAccessNoAnswerToOldLink,
  RegisterAccessTrainingAccessAnswered,
  RegisterAccessAnsweredInReset
} register_access_rule_e;

// Checks the register accesses of the remote and of the Protocol Layer on their
// path through the Adapter to the registers and back. The checkers of the two
// buses check the format of a completion
class register_access_scoreboard extends
    adapter_checker #(register_access_rule_e);
  uvm_analysis_imp_local #(sideband_packet, register_access_scoreboard)
      local_imp;
  uvm_analysis_imp_target #(register_target_access, register_access_scoreboard)
      target_imp;

  // Requests without an answer yet, indexed by their tag
  local register_access_request remote_requests[bit [4:0]];
  local register_access_request local_requests[bit [4:0]];

  // Requests whose link went down or was down already. They may still reach the
  // registers, but the next link must not get an answer to them
  local register_access_request abandoned[$];

  // The same for all earlier links
  local register_access_request forgotten[bit [4:0]];

  // Start of the last link that came up
  local realtime last_link_since;

  // Requests that were refused for an error in them, although the registers got
  // an access that fits. That access may belong to another open request
  local register_access_request doubtful[$];

  // Software holds the registers in reset
  local bit reset_is_held;

  local realtime longest_wait;
  local realtime total_wait;
  local int unsigned completed;
  local int unsigned refused;

  // Offsets below this one belong to the registers that every link has
  localparam bit [19:0] NEAR_OFFSETS = 20'h40;
  localparam bit [3:0] FIRST_BLOCK = 4'h0;
  localparam bit [3:0] LAST_MEMORY_BLOCK = 4'h3;
  localparam bit [3:0] SHADOWED_REGISTERS = 4'hF;

  `uvm_component_utils(register_access_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    local_imp = new("local_imp", this);
    target_imp = new("target_imp", this);
  endfunction

  virtual function string rule_name(register_access_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    remote_requests.delete();
    local_requests.delete();
    abandoned.delete();
    forgotten.delete();
    last_link_since = 0;
    reset_is_held = 0;
    doubtful.delete();
  endfunction

  // Lost link gives no more answers
  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    follow_link();
    if (is_link_down(link.rdi) && !link.has_new_link()) abandon_requests();
  endfunction

  // Training may end without a link
  virtual function void note_rdi_event(layer_event item);
    follow_link();
    judge_waiting_accesses();
    if (!link.has_link) abandon_requests();
  endfunction

  // "All sideband requests that expect a response have an 8ms timeout", and the
  // remote may send requests as soon as the link trains
  local function void judge_waiting_accesses();
    foreach (remote_requests[tag])
      if (remote_requests[tag].came_in_training &&
          $realtime - remote_requests[tag].arrival > cfg.answer_limit)
        judge_training_access(remote_requests[tag], 0);
    foreach (remote_requests[tag])
      if (remote_requests[tag].met_reset &&
          $realtime - remote_requests[tag].arrival > cfg.answer_limit)
        judge_access_in_reset(remote_requests[tag]);
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    judge_waiting_accesses();
    reset_is_held = item.settings.link_reset;
    if (reset_is_held)
      foreach (remote_requests[tag]) remote_requests[tag].met_reset = 1;
  endfunction

  // Timeout of the remote also applies here, however long software takes.
  // The limit is the timeout of the remote, and not the one that our software
  // sets for its own requests. A PHY that withholds credits is no excuse, as a
  // completion doesn't need one
  local function void judge_access_in_reset(register_access_request request);
    realtime waited = $realtime - request.arrival;
    if (!request.met_reset) return;
    request.met_reset = 0;
    `AGENT_CHECK_RULE(RegisterAccessAnsweredInReset, waited <= cfg.answer_limit,
                ("expected an answer to %s within %0.0f clocks, actual %0.0f",
                 request.convert2string(),
                 cfg.answer_limit / cfg.clock_period,
                 waited / cfg.clock_period))
  endfunction

  local function void judge_training_access(register_access_request request,
                                            bit is_answered);
    if (!request.came_in_training || request.was_judged) return;
    request.was_judged = 1;
    `AGENT_CHECK_RULE(RegisterAccessTrainingAccessAnswered, is_answered,
                ("expected an answer to %s within %0.0f clocks, actual none",
                 request.convert2string(),
                 cfg.answer_limit / cfg.clock_period))
  endfunction

  local function void abandon_requests();
    forget_old_requests();
    foreach (remote_requests[tag]) abandoned.push_back(remote_requests[tag]);
    remote_requests.delete();
  endfunction

  // Until the link is there its start may still move
  local function void follow_link();
    if (link.has_link) last_link_since = link.link_since;
  endfunction

  local function bit is_from_old_link(register_access_request request);
    return request.packet.start_time < link.link_since;
  endfunction

  // Next link after them has ended as well, and it returned no answer to
  // them
  local function void forget_old_requests();
    register_access_request kept[$];
    foreach (abandoned[i])
      if (abandoned[i].packet.start_time < last_link_since) begin
        void'(evaluate(RegisterAccessNoAnswerToOldLink, 1));
        forgotten[abandoned[i].packet.tag] = abandoned[i];
      end else kept.push_back(abandoned[i]);
    abandoned = kept;
  endfunction

  // Request that arrives as the link goes down may still be served
  virtual function void note_message(sideband_packet packet);
    judge_waiting_accesses();
    if (is_register_request(packet.opcode) &&
        packet.direction == SidebandDirectionFromRemote) begin
      register_access_request request = accept(packet, 0);
      request.came_in_training = link.has_new_link();
      request.met_reset = reset_is_held;
      if (link.was_lost(packet)) abandoned.push_back(request);
      else begin
        if (remote_requests.exists(packet.tag))
          note_reuse(remote_requests[packet.tag]);
        remote_requests[packet.tag] = request;
        forgotten.delete(packet.tag);
      end
    end
    if (!is_completion(packet.opcode) || packet.direction == SidebandDirectionFromRemote ||
        packet.is_stall()) return;
    if (remote_requests.exists(packet.tag)) begin
      void'(evaluate(RegisterAccessRemoteCompletionHasRequest, 1));
      note_wait(packet, remote_requests[packet.tag].arrival);
      judge_training_access(remote_requests[packet.tag], 1);
      judge_access_in_reset(remote_requests[packet.tag]);
      judge(packet, remote_requests[packet.tag]);
      remote_requests.delete(packet.tag);
    end else judge_late_answer(packet);
  endfunction

  // Without a link the PHY drops the answer, so it can't be confused with
  // another one
  local function void judge_late_answer(sideband_packet completion);
    foreach (abandoned[i])
      if (abandoned[i].packet.tag == completion.tag) begin
        if (link.has_link && is_from_old_link(abandoned[i]))
          `AGENT_CHECK_RULE(RegisterAccessNoAnswerToOldLink,
                      completion.start_time < link.link_since,
                      ("expected no answer to %s of the link before, actual %s",
                       abandoned[i].convert2string(),
                       completion.convert2string()))
        abandoned.delete(i);
        return;
      end
    if (!link.has_link || completion.start_time < link.link_since) return;
    if (forgotten.exists(completion.tag))
      `AGENT_CHECK_RULE(RegisterAccessNoAnswerToOldLink, 0,
                  ("expected no answer to %s of an old link, actual %s",
                   forgotten[completion.tag].convert2string(),
                   completion.convert2string()))
    else
      `AGENT_CHECK_RULE(RegisterAccessRemoteCompletionHasRequest, 0,
                  ("expected the tag of an open request on RDI, actual %s",
                   completion.convert2string()))
  endfunction

  virtual function void write_local(sideband_packet packet);
    if (packet.direction == SidebandDirectionToRemote) begin
      if (is_register_request(packet.opcode)) begin
        if (local_requests.exists(packet.tag))
          note_reuse(local_requests[packet.tag]);
        local_requests[packet.tag] = accept(packet, 1);
      end
      return;
    end
    if (!is_completion(packet.opcode) || packet.is_stall()) return;
    `AGENT_CHECK_RULE(RegisterAccessLocalCompletionHasRequest,
                local_requests.exists(packet.tag),
                ("expected the tag of an open request on FDI, actual %s",
                 packet.convert2string()))
    if (!local_requests.exists(packet.tag)) return;
    `uvm_info("local_access",
              $sformatf("%s to %0d answered by the registers 0b%0b, %s",
                        local_requests[packet.tag].convert2string(),
                        local_requests[packet.tag].packet.destination,
                        local_requests[packet.tag].access != null,
                        packet.status.name()), UVM_HIGH)
    judge(packet, local_requests[packet.tag]);
    local_requests.delete(packet.tag);
  endfunction

  // Requester reuses a tag only after it has an answer, so a request that is
  // still open here was lost
  local function void note_reuse(register_access_request request);
    `AGENT_CHECK_RULE(RegisterAccessCompleted, 0,
                ("expected an answer to %s before its tag is used again, %s",
                 request.convert2string(), "actual none"))
  endfunction

  local function register_access_request accept(sideband_packet packet,
                                                bit is_local);
    accept = register_access_request::type_id::create("request");
    accept.packet = packet;
    accept.is_local = is_local;
    accept.arrival = $realtime;
    if (remote_requests.num() == 0 && local_requests.num() == 0)
      doubtful.delete();
  endfunction

  local function void note_wait(sideband_packet completion, realtime since);
    realtime waited = $realtime - since;
    completed++;
    refused += completion.status != SidebandStatusSuccessfulCompletion;
    total_wait += waited;
    if (waited > longest_wait) longest_wait = waited;
  endfunction

  // Each request reaches the registers at most once, and no other access does
  virtual function void write_target(register_target_access access);
    register_access_request cause = find_cause(access);
    `AGENT_CHECK_RULE(RegisterAccessTargetAccessHasRequest, cause != null,
                ("expected an access with a request, actual %s",
                 access.convert2string()))
    if (cause == null) return;
    `AGENT_CHECK_RULE(RegisterAccessTargetSenderNamed, is_sender_right(access),
                ("expected the side that requested it, actual %s",
                 access.convert2string()))
    cause.access = access;
    cause.access_time = $realtime;
  endfunction

  local function bit is_sender_right(register_target_access access);
    if (access.request.is_remote === 1) begin
      foreach (remote_requests[tag])
        if (is_seen_as(remote_requests[tag], access)) return 1;
      foreach (abandoned[i]) if (is_seen_as(abandoned[i], access)) return 1;
    end
    if (access.request.is_remote === 0)
      foreach (local_requests[tag])
        if (is_seen_as(local_requests[tag], access)) return 1;
    return 0;
  endfunction

  // Both sides may send the same request at the same time, so the search starts
  // with the side that the pin names
  local function register_access_request find_cause(
      register_target_access access);
    if (access.request.is_remote === 0)
      foreach (local_requests[tag])
        if (is_seen_as(local_requests[tag], access)) return local_requests[tag];
    foreach (remote_requests[tag])
      if (is_seen_as(remote_requests[tag], access)) return remote_requests[tag];
    foreach (local_requests[tag])
      if (is_seen_as(local_requests[tag], access)) return local_requests[tag];
    foreach (abandoned[i])
      if (is_seen_as(abandoned[i], access)) return abandoned[i];
    return null;
  endfunction

  // Two equal requests can't be distinguished at the registers, so the answer
  // may have been assigned to the other one. A request with an undefined
  // destination has no answer there, so it can only lose one
  local function void swap_with_twin(sideband_packet completion,
                                     register_access_request request);
    foreach (remote_requests[tag])
      if (try_to_swap(completion, request, remote_requests[tag])) return;
    foreach (local_requests[tag])
      if (try_to_swap(completion, request, local_requests[tag])) return;
    foreach (abandoned[i])
      if (try_to_swap(completion, request, abandoned[i])) return;
    foreach (doubtful[i])
      if (doubtful[i].access_time >= request.arrival &&
          try_to_swap(completion, request, doubtful[i])) return;
  endfunction

  local function bit try_to_swap(sideband_packet completion,
                                 register_access_request request,
                                 register_access_request twin);
    register_target_access access = twin.access;
    realtime access_time = twin.access_time;
    if (twin == request) return 0;
    if (access == null) begin
      // Only the other request reached the registers
      if (request.access == null || !is_refused_unasked(completion, request) ||
          !is_seen_as(twin, request.access)) return 0;
    end else if (request.packet.has_undefined_destination() ||
                 !is_seen_as(request, access, 0) || !fits(completion, access))
      return 0;
    twin.access = request.access;
    twin.access_time = request.access_time;
    request.access = access;
    request.access_time = access_time;
    return 1;
  endfunction

  local function bit is_seen_as(register_access_request request,
                                register_target_access access,
                                bit is_unanswered = 1);
    sideband_packet packet = request.packet;
    target_request_s seen = access.request;
    bit is_write = !is_register_read(packet.opcode);
    return (!is_unanswered || request.access == null) &&
           seen.is_write === is_write &&
           seen.is_64_bit === is_64_bit_request(packet.opcode) &&
           seen.byte_enable === packet.byte_enable &&
           seen.offset === offset_of(request) &&
           (!is_write || seen.data === packet.data);
  endfunction

  // Registers start with the capability of the link, and the build sets
  // where the first block of memory registers begins
  local function bit [23:0] offset_of(register_access_request request);
    offset_of = request.packet.address[19:0];
    if (!request.is_for_link_capability()) offset_of += cfg.first_block_base;
  endfunction

  local function bit has_reserved_locator(register_access_request request);
    bit [3:0] locator = request.packet.address[23:20];
    if (locator == SHADOWED_REGISTERS) return 0;
    return locator > (request.is_for_link_capability() ? FIRST_BLOCK
                                                       : LAST_MEMORY_BLOCK);
  endfunction

  // Poisoned read may still reach the registers
  local function void judge(sideband_packet completion,
                            register_access_request request);
    bit is_refused = completion.status == SidebandStatusUnsupportedRequest;
    if (request.access == null || !fits(completion, request.access) ||
        request.packet.has_undefined_destination())
      swap_with_twin(completion, request);
    if (request.access != null && is_refused_unasked(completion, request))
      doubtful.push_back(request);
    if (request.packet.poison)
      `AGENT_CHECK_RULE(RegisterAccessPoisonRefused, is_refused &&
                  (request.access == null || !request.access.request.is_write),
                  ("expected UR and no write for a poisoned request, %s",
                   {"actual ", completion.convert2string()}))
    else if (request.packet.has_undefined_destination())
      `AGENT_CHECK_RULE(RegisterAccessUndefinedDestinationRefused,
                  is_refused && request.access == null,
                  ("expected UR for destination 0b%0b in %s, actual %s",
                   request.packet.destination, request.convert2string(),
                   completion.convert2string()))
    else if (request.packet.is_broken_request())
      `AGENT_CHECK_RULE(RegisterAccessBrokenRequestRefused, is_refused &&
                  (request.access == null || !request.access.request.is_write),
                  ("expected UR and no write for the undefined value in %s, %s",
                   request.convert2string(),
                   {"actual ", completion.convert2string()}))
    else if (has_reserved_locator(request))
      `AGENT_CHECK_RULE(RegisterAccessReservedLocatorRefused, is_refused,
                  ("expected UR for a reserved locator, actual %s",
                   completion.convert2string()))
    else if (cfg.plays_registers) judge_answer(completion, request);
  endfunction

  // Access to registers that aren't built is refused without an access to
  // the registers
  local function bit may_refuse_alone(sideband_packet completion,
                                      register_access_request request);
    bit is_built = request.packet.address[23:20] == FIRST_BLOCK &&
                   request.packet.address[19:0] < NEAR_OFFSETS;
    return !is_built && completion.status == SidebandStatusUnsupportedRequest;
  endfunction

  // Request with an error in itself is refused without an access as well
  local function bit is_refused_unasked(sideband_packet completion,
                                        register_access_request request);
    bit is_wrong = request.packet.poison ||
                   request.packet.is_broken_request() ||
                   request.packet.has_undefined_destination();
    return may_refuse_alone(completion, request) ||
           is_wrong && completion.status == SidebandStatusUnsupportedRequest;
  endfunction

  local function void judge_answer(sideband_packet completion,
                                   register_access_request request);
    bit is_plausible;
    is_plausible = request.access != null ||
                   may_refuse_alone(completion, request);

    // PHY's registers are in the same block as those of the Adapter
    if (request.is_local)
      `AGENT_CHECK_RULE(RegisterAccessProtocolAccessAnswered, is_plausible,
                  ("expected a register request for %s to layer %0d, %s",
                   request.convert2string(), request.packet.destination,
                   {"actual only ", completion.convert2string()}))
    else
      `AGENT_CHECK_RULE(RegisterAccessAnswerComesFromRegisters, is_plausible,
                  ("expected a register request for %s, actual only %s",
                   request.convert2string(), completion.convert2string()))
    if (request.access == null) return;
    `AGENT_CHECK_RULE(RegisterAccessAnswerPassedOn, fits(completion, request.access),
                ("expected the answer of %s, actual %s",
                 request.access.convert2string(), completion.convert2string()))
  endfunction

  local function bit fits(sideband_packet completion,
                          register_target_access access);
    target_response_s answer = access.response;
    if (answer.is_unsupported) return completion.status == SidebandStatusUnsupportedRequest;
    if (answer.has_failed) return completion.status == SidebandStatusCompleterAbort;
    if (completion.status != SidebandStatusSuccessfulCompletion) return 0;
    case (completion.opcode)
      SidebandOpcodeCompletionWith64Data: return completion.data == answer.data;
      SidebandOpcodeCompletionWith32Data:
        return completion.data[31:0] == answer.data[31:0];
      default: return 1;
    endcase
  endfunction

  protected virtual function void check_end();
    int unsigned missing = remote_requests.size() + local_requests.size();
    judge_waiting_accesses();
    forget_old_requests();
    `AGENT_CHECK_RULE(RegisterAccessCompleted, missing == 0,
                ("expected an answer to every access, actual %0d without one",
                 missing))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (completed == 0) return;
    `uvm_info("completion_wait",
              $sformatf("%0d accesses, %0d refused, most %0d mean %0d clocks",
                        completed, refused, longest_wait / cfg.clock_period,
                        total_wait / completed / cfg.clock_period), UVM_LOW)
  endfunction
endclass
