typedef enum int {
  SidebandLinkWordLength,
  SidebandLinkGapLength,
  SidebandLinkLowWhenIdle,
  SidebandLinkResponseHasRequest,
  SidebandLinkOneLinkRequestOpen,
  SidebandLinkResponseInTime,
  SidebandLinkTagUnique,
  SidebandLinkCompletionHasRequest,
  SidebandLinkCompletionEchoesRequest,
  SidebandLinkCompletionFitsRequest,
  SidebandLinkRegisterCreditAvailable
} sideband_link_rule_e;

// Checks the rules between packets, for both directions of one link
class sideband_link_checker extends
    protocol_rule_checker #(sideband_link_rule_e);
  sideband_config cfg;

  // For packets that no sideband monitor samples, as on a configuration bus
  uvm_analysis_imp #(sideband_packet, sideband_link_checker) packet_imp;

  local bit is_link_down;

  // Indexed by the direction of the requests
  local sideband_open_requests open_requests[2];

  `uvm_component_utils(sideband_link_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
  endfunction

  virtual function void write(sideband_packet packet);
    check_packet(packet);
  endfunction

  virtual function string rule_name(sideband_link_rule_e rule);
    return rule.name();
  endfunction

  virtual function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    forget_history();
  endfunction

  // For a reset, which ends all open exchanges
  function void forget_history();
    foreach (open_requests[side]) begin
      open_requests[side] = new();
      open_requests[side].credits = cfg.register_credits;
    end
  endfunction

  // Requests sent while the link is down get no response
  virtual function void set_link_down(bit is_down);
    is_link_down = is_down;
    start_anew();
  endfunction

  virtual function bit is_switched_off();
    return is_link_down;
  endfunction

  // For a new link initialization, which resets credits and tags
  function void start_anew();
    sideband_open_requests previous_requests[2] = open_requests;
    forget_history();
    foreach (previous_requests[side])
      foreach (previous_requests[side].messages[open])
        if (cfg.survives_link_loss(open))
          open_requests[side].messages[open] = previous_requests[side].messages[open];
  endfunction

  // {SBINIT out of Reset} repeats until both dies have received it. One die may
  // therefore have continued already and requested {SBINIT done}.
  local function void restart_history();
    bit asked[2];
    foreach (asked[side])
      asked[side] = open_requests[side].messages.exists(SidebandMsgSbInitDoneReq);
    start_anew();
    foreach (asked[side])
      if (asked[side]) open_requests[side].messages[SidebandMsgSbInitDoneReq] = $realtime;
  endfunction

  function void check_word_length(sideband_direction_e direction,
                                  int unsigned bits);
    `AGENT_CHECK_RULE(SidebandLinkWordLength, bits == HEADER_BITS,
                ("%s expected %0d strobes in one transfer, actual %0d",
                 direction.name(), HEADER_BITS, bits))
  endfunction

  function void check_gap(sideband_direction_e direction, realtime gap);
    // Half a bit of tolerance for rounding of the time unit
    `AGENT_CHECK_RULE(SidebandLinkGapLength,
                gap + cfg.unit_interval / 2 >=
                cfg.minimum_gap * cfg.unit_interval,
                ("%s expected at least %0d unit intervals low, actual %0.1f",
                 direction.name(), cfg.minimum_gap, gap / cfg.unit_interval))
  endfunction

  function void check_idle_low(sideband_direction_e direction, bit is_low);
    `AGENT_CHECK_RULE(SidebandLinkLowWhenIdle, is_low,
                ("%s expected data low without a strobe, actual high",
                 direction.name()))
  endfunction

  function void check_packet(sideband_packet packet);
    if (is_link_down) return;
    if (packet.is_clock_pattern) begin
      start_anew();
      return;
    end
    if (packet.message == SidebandMsgSbInitOutOfReset) restart_history();
    if (is_register_request(packet.opcode)) check_register_request(packet);
    else if (is_completion(packet.opcode)) check_completion(packet);
    else if (is_message(packet.opcode)) begin
      if (sideband_message_table::get().is_request(packet.message)) begin
        // Stall announces a request without being one
        if (!packet.is_stall()) check_request(packet);
      end
      else if (sideband_message_table::get().is_response(packet.message))
        check_response(packet);
      if (packet.message == SidebandMsgNopCrd)
        open_requests[!packet.direction].credits += packet.message_info;
    end
    if (!is_message(packet.opcode) && packet.credit_return)
      open_requests[!packet.direction].credits++;
  endfunction

  local function void check_register_request(sideband_packet packet);
    sideband_open_requests sender_requests = open_requests[packet.direction];
    `AGENT_CHECK_RULE(SidebandLinkTagUnique, !sender_requests.accesses.exists(packet.tag),
                ("%s expected a tag not in use, actual %s",
                 packet.direction.name(), packet.convert2string()))
    if (cfg.has_link_credits)
      `AGENT_CHECK_RULE(SidebandLinkRegisterCreditAvailable, sender_requests.credits > 0,
                  ("%s expected a credit, actual none for %s",
                   packet.direction.name(), packet.convert2string()))
    if (sender_requests.credits > 0) sender_requests.credits--;
    sender_requests.accesses[packet.tag] = packet;
    sender_requests.send_end_time[packet.tag] = $realtime;
  endfunction

  local function void check_completion(sideband_packet packet);
    sideband_open_requests receiver_requests = open_requests[!packet.direction];
    sideband_packet request;

    // Completion that started before the request had left belongs to an
    // earlier request, so the tag stays in use
    bit is_answer = receiver_requests.accesses.exists(packet.tag) &&
                    packet.start_time > receiver_requests.send_end_time[packet.tag];
    `AGENT_CHECK_RULE(SidebandLinkCompletionHasRequest, is_answer,
                ("%s expected the tag of an open request, actual %s",
                 packet.direction.name(), packet.convert2string()))
    if (!is_answer) return;
    request = receiver_requests.accesses[packet.tag];

    // "The same value that the original request had", including its reserved
    // bits
    `AGENT_CHECK_RULE(SidebandLinkCompletionEchoesRequest,
                packet.byte_enable == request.byte_enable_seen(),
                ("%s expected byte enables 0x%02h, actual %s",
                 packet.direction.name(), request.byte_enable_seen(),
                 packet.convert2string()))
    `AGENT_CHECK_RULE(SidebandLinkCompletionFitsRequest, packet.has_data_for(request),
                ("%s expected a completion for %s, actual %s",
                 packet.direction.name(), request.convert2string(),
                 packet.convert2string()))
    if (!packet.is_stall()) receiver_requests.accesses.delete(packet.tag);
  endfunction

  local function void check_request(sideband_packet packet);
    sideband_message_table messages = sideband_message_table::get();
    sideband_open_requests sender_requests = open_requests[packet.direction];
    if (messages.is_link_management_request(packet.message)) begin
      sideband_msg_e blocker = open_link_request(sender_requests, packet);

      // LinkError request waits for the response to an older request and then
      // ends all others
      if (packet.message == SidebandMsgLinkMgmtRdiReqLinkError) begin
        check_linkerror_request(sender_requests, blocker, packet);
        foreach (open_requests[side]) abandon_link_requests(open_requests[side]);
      end else
        `AGENT_CHECK_RULE(SidebandLinkOneLinkRequestOpen, blocker == SidebandMsgUndefined,
                    ("%s expected no open request, actual %s before %s",
                     packet.direction.name(), blocker.name(),
                     packet.convert2string()))
    end
    if (is_overtaken(packet)) begin
      sender_requests.abandoned[packet.message] = 1;
      return;
    end

    // Response to the previous request was already in transmission, and it
    // answers both requests
    if (sender_requests.late_response_time.exists(packet.message) &&
        packet.start_time <= sender_requests.late_response_time[packet.message])
      sender_requests.abandoned[packet.message] = 1;
    else sender_requests.messages[packet.message] = $realtime;
  endfunction

  // The other die has requested LinkError and waits for the response. That die
  // doesn't have to answer a request that crossed its own.
  local function bit is_overtaken(sideband_packet packet);
    return packet.message != SidebandMsgLinkMgmtRdiReqLinkError &&
           sideband_message_table::get().is_link_management_request(
               packet.message) &&
           !cfg.survives_link_loss(packet.message) &&
           open_requests[!packet.direction].messages.exists(SidebandMsgLinkMgmtRdiReqLinkError);
  endfunction

  // "The source of these messages must only have one outstanding request at a
  // time". If a response never arrives, the timeout ends the wait.
  local function void check_linkerror_request(
      sideband_open_requests sender_requests, sideband_msg_e blocker,
      sideband_packet packet);
    realtime waited = 0;
    if (cfg.request_timeout == 0) return;
    if (blocker != SidebandMsgUndefined)
      waited = $realtime - sender_requests.messages[blocker];
    `AGENT_CHECK_RULE(SidebandLinkOneLinkRequestOpen,
                blocker == SidebandMsgUndefined || waited >= cfg.request_timeout,
                ({"%s expected no request open for less than %0t, actual %s ",
                  "for %0t before %s"}, packet.direction.name(),
                 cfg.request_timeout, blocker.name(), waited,
                 packet.convert2string()))
  endfunction

  // Each message code permits one open request per source
  local function sideband_msg_e open_link_request(
      sideband_open_requests sender_requests, sideband_packet packet);
    sideband_message_table messages = sideband_message_table::get();
    foreach (sender_requests.messages[open])
      if (messages.is_link_management_request(open) &&
          messages.describe(open).code == packet.message_code)
        return open;
    return SidebandMsgUndefined;
  endfunction

  local function void abandon_link_requests(sideband_open_requests sender_requests);
    sideband_msg_e finished[$];
    foreach (sender_requests.messages[open])
      if (open != SidebandMsgLinkMgmtRdiReqLinkError &&
          !cfg.survives_link_loss(open) &&
          sideband_message_table::get().is_link_management_request(open))
        finished.push_back(open);
    foreach (finished[i]) begin
      sender_requests.messages.delete(finished[i]);
      sender_requests.abandoned[finished[i]] = 1;
    end
  endfunction

  // For a test that delayed the design's responses until this call. Responses
  // of the remote keep their time limit, because the remote has no reason for a
  // delay.
  function void restart_response_times();
    foreach (open_requests[SidebandDirectionFromRemote].messages[request])
      open_requests[SidebandDirectionFromRemote].messages[request] = $realtime;
  endfunction

  // Time for which this request of the remote has been open, counted from the
  // last Stall, or 0 without an open request
  function realtime age_of(sideband_msg_e request);
    if (!open_requests[SidebandDirectionFromRemote].messages.exists(request)) return 0;
    return $realtime - open_requests[SidebandDirectionFromRemote].messages[request];
  endfunction

  // Additional time for a late response, from an environment that has a reason
  // for the delay
  protected virtual function realtime excused_wait(
      sideband_direction_e answering, realtime elapsed);
    return 0;
  endfunction

  local function sideband_msg_e abandoned_request(
      sideband_open_requests receiver_requests, sideband_msg_e response);
    foreach (receiver_requests.abandoned[request])
      if (sideband_message_table::get().answers(response, request))
        return request;
    return SidebandMsgUndefined;
  endfunction

  local function void check_response(sideband_packet packet);
    sideband_message_table messages = sideband_message_table::get();
    sideband_open_requests receiver_requests = open_requests[!packet.direction];
    sideband_msg_e request = SidebandMsgUndefined;
    foreach (receiver_requests.messages[open])
      if (messages.answers(packet.message, open)) request = open;
    if (request == SidebandMsgUndefined) begin
      sideband_msg_e late = abandoned_request(receiver_requests, packet.message);
      if (late != SidebandMsgUndefined) begin
        receiver_requests.abandoned.delete(late);
        receiver_requests.late_response_time[late] = $realtime;
        return;
      end
    end
    `AGENT_CHECK_RULE(SidebandLinkResponseHasRequest, request != SidebandMsgUndefined,
                ("%s expected an open request, actual %s",
                 packet.direction.name(), packet.convert2string()))
    if (request == SidebandMsgUndefined) return;
    check_response_time(packet.direction, request,
                        $realtime - receiver_requests.messages[request]);

    // Stall restarts the requester's timer and keeps the request open. A
    // Stall after the timeout has no effect.
    if (packet.is_stall()) begin
      if (cfg.request_timeout == 0 ||
          $realtime - receiver_requests.messages[request] < cfg.request_timeout)
        receiver_requests.messages[request] = $realtime;
    end
    else receiver_requests.messages.delete(request);
  endfunction

  local function void check_response_time(sideband_direction_e answering,
                                          sideband_msg_e request,
                                          realtime elapsed);
    realtime limit = cfg.response_limit;
    if (answering == SidebandDirectionFromRemote ? cfg.remote_may_be_late
                                 : cfg.local_may_be_late) return;
    if (sideband_message_table::get().asks_for_sleep(request))
      limit = cfg.pm_response_limit;
    else if (limit != 0) limit += excused_wait(answering, elapsed);
    if (limit == 0) return;
    `AGENT_CHECK_RULE(SidebandLinkResponseInTime, elapsed <= limit,
                ("%s expected an answer to %s within %0t, actual %0t",
                 answering.name(), request.name(), limit, elapsed))
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);

    // In a run that stopped early the link may have been going down, which ends
    // the wait
    if (cfg.was_cut_short) return;
    foreach (open_requests[side]) begin
      sideband_open_requests open = open_requests[side];
      foreach (open.messages[request])
        check_response_time(sideband_direction_e'(!side), request,
                            $realtime - open.messages[request]);
    end
  endfunction
endclass
