typedef enum int {
  ProtocolRequestNopShownInReset,
  ProtocolRequestResetRequestPermitted,
  ProtocolRequestActiveRequestedWhenPresent,
  ProtocolRequestActiveRequestedForUser,
  ProtocolRequestActiveHasCause,
  ProtocolRequestRetrainEndsWithNop,
  ProtocolRequestRetrainEndsWithActive,
  ProtocolRequestRetrainOnlyInRawFormat,
  ProtocolRequestUserExitForwarded,
  ProtocolRequestUserRetrainForwarded,
  ProtocolRequestHasCause,
  ProtocolRequestStable,
  ProtocolRequestActiveHeld,
  ProtocolRequestNoPowerManagementRequested,
  ProtocolRequestPmnakEndsWithActive
} protocol_request_rule_e;

// Checks lp_state_req against the requests of the user and the state of the
// link
class protocol_request_checker extends
    protocol_checker #(protocol_request_rule_e);
  `uvm_component_utils(protocol_request_checker)

  // Clocks since software last had the request asserted. A request is a
  // level, so it ends when software removes it.
  local int unsigned clocks_unasked[REQUESTS];

  // Since the start of the present state
  local bit nop_seen;
  local bit active_after_nop;

  // Clocks since pl_inband_pres fell, as the block may have acted on the
  // old value
  local int unsigned clocks_absent;

  // Clocks in Active without any other request
  local int unsigned clocks_quiet;

  // Maximum number of flops from an input to a request
  localparam int unsigned REACTION_CLOCKS = 3;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(protocol_request_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    super.restart();
    foreach (clocks_unasked[i]) clocks_unasked[i] = REACTION_CLOCKS + 1;
    nop_seen = 0;
    active_after_nop = 0;
    clocks_absent = REACTION_CLOCKS;
    clocks_quiet = 0;
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    if (past.fdi.pl_state_sts != now.fdi.pl_state_sts) begin
      nop_seen = 0;
      active_after_nop = 0;
    end

    // NOP of this clock is the gap that the spec requires
    judge_hold(past, now);
    if (now.fdi.lp_state_req == RequestNop) nop_seen = 1;
    if (now.fdi.lp_state_req == RequestActive && nop_seen)
      active_after_nop = 1;
    if (now.fdi.pl_inband_pres) clocks_absent = 0;
    else clocks_absent++;
    note_wishes(now);
    if (now.fdi.lp_state_req != past.fdi.lp_state_req) judge_change(past, now);
    await_requests(past, now);
  endfunction

  // Adapter may rely on a request without glitches
  local function void judge_hold(protocol_pins_s past, protocol_pins_s now);
    if (now.fdi.pl_state_sts == StatusActive &&
        asks_at_most(now, UserRequestActive)) clocks_quiet++;
    else clocks_quiet = 0;
    if (clocks_quiet > REACTION_CLOCKS)
      `AGENT_CHECK_RULE(ProtocolRequestActiveHeld, now.fdi.lp_state_req == RequestActive,
                  ("expected a request for Active during Active, actual %s",
                   request_name(now.fdi.lp_state_req)))
    for (int unsigned i = UserRequestActive; i < UserRequestLinkError; i++) begin
      user_request_e request = user_request_e'(i);
      if (!asks(past.user, request) || !asks(now.user, request) ||
          !asks_at_most(past, request) ||
          !asks_at_most(now, request) ||
          past.fdi.pl_state_sts != now.fdi.pl_state_sts ||
          past.fdi.lp_state_req != state_request_of(request) ||
          !can_act(request, now.fdi.pl_state_sts)) continue;
      `AGENT_CHECK_RULE(ProtocolRequestStable,
                  now.fdi.lp_state_req == past.fdi.lp_state_req,
                  ("expected %s without a gap, actual %s",
                   request_name(past.fdi.lp_state_req),
                   request_name(now.fdi.lp_state_req)))
    end
  endfunction

  // In Reset and Retrain NOP has to separate an old request from a new one
  local function bit can_act(user_request_e request, logic [3:0] status);
    if (status == StatusReset && !nop_seen) return 0;
    case (request)
      UserRequestActive:    return status != StatusRetrain || active_after_nop;
      UserRequestRetrain:   return status == StatusActive;
      UserRequestLinkReset: return status inside {StatusReset, StatusActive,
                                           StatusRetrain};
      default:       return status inside {StatusReset, StatusActive,
                                           StatusRetrain, StatusLinkReset};
    endcase
  endfunction

  local function void note_wishes(protocol_pins_s pins);
    for (int unsigned i = 0; i < REQUESTS; i++)
      if (pins.user.requests[i]) clocks_unasked[i] = 0;
      else if (clocks_unasked[i] <= REACTION_CLOCKS) clocks_unasked[i]++;
  endfunction

  local function void judge_change(protocol_pins_s past, protocol_pins_s now);
    logic [3:0] request = now.fdi.lp_state_req;
    string name = request_name(request);
    `AGENT_CHECK_RULE(ProtocolRequestNoPowerManagementRequested,
                      !requests_power_management(request),
                ("expected no request for L1 or L2, actual %s", name))
    if (past.fdi.pl_state_sts == StatusReset &&
        now.fdi.pl_state_sts == StatusReset && request != RequestNop)
      `AGENT_CHECK_RULE(ProtocolRequestResetRequestPermitted,
                  request inside {RequestActive, RequestLinkReset,
                                  RequestDisabled},
                  ("expected Active, LinkReset or Disabled in Reset, actual %s",
                   name))
    if (request == RequestRetrain)
      `AGENT_CHECK_RULE(ProtocolRequestRetrainOnlyInRawFormat,
                  now.user.status.protocol_valid &&
                  now.user.status.format == FORMAT_RAW,
                  ("expected Raw Format stored before it, actual 0b%0b 0b%04b",
                   now.user.status.protocol_valid, now.user.status.format))
    judge_cause(UserRequestRetrain, now);
    judge_cause(UserRequestLinkReset, now);
    judge_cause(UserRequestDisabled, now);
    if (request == RequestActive && clocks_absent >= REACTION_CLOCKS)
      `AGENT_CHECK_RULE(ProtocolRequestActiveHasCause, is_wanted(UserRequestActive),
                  ("expected no request without a link and a user, actual %s",
                   name))
  endfunction

  local function bit is_wanted(user_request_e request);
    return clocks_unasked[request] <= REACTION_CLOCKS;
  endfunction

  local function void judge_cause(user_request_e request, protocol_pins_s now);
    if (now.fdi.lp_state_req != state_request_of(request)) return;
    `AGENT_CHECK_RULE(ProtocolRequestHasCause, is_wanted(request),
                ("expected no %s without the user, actual one",
                 request_name(now.fdi.lp_state_req)))
  endfunction

  // Requests come from a flop, so NOP can't be visible in the first clock
  // of a Retrain. A Retrain that ends in that clock doesn't require NOP.
  local function bit owes_nop(protocol_pins_s past, protocol_pins_s now);
    return past.fdi.pl_state_sts == StatusRetrain &&
           now.fdi.pl_state_sts == StatusRetrain &&
           asks_at_most(past, UserRequestActive) &&
           asks_at_most(now, UserRequestActive);
  endfunction

  local function void await_requests(protocol_pins_s past, protocol_pins_s now);
    logic [3:0] status = now.fdi.pl_state_sts;
    logic [3:0] request = now.fdi.lp_state_req;
    bit wants_up = asks_at_most(now, UserRequestActive);
    bit wants_active = wants_up && asks(now.user, UserRequestActive);
    await(ProtocolRequestNopShownInReset, status == StatusReset, nop_seen,
          "NOP after the move to Reset");
    await(ProtocolRequestActiveRequestedWhenPresent,
          status == StatusReset && wants_up && now.fdi.pl_inband_pres &&
          now.fdi.pl_protocol_vld, active_after_nop,
          "NOP and then Active with a link present");
    await(ProtocolRequestActiveRequestedForUser,
          wants_active && status inside {StatusReset, StatusLinkReset,
                                         StatusDisabled, StatusLinkError},
          status == StatusReset ? active_after_nop : request == RequestActive,
          "a request for Active when the user requests it");
    await(ProtocolRequestRetrainEndsWithNop, owes_nop(past, now), nop_seen,
          "NOP in Retrain");
    await(ProtocolRequestRetrainEndsWithActive, status == StatusRetrain && wants_up,
          active_after_nop, "NOP and then Active in Retrain");
    await(ProtocolRequestPmnakEndsWithActive, status == StatusActivePmnak && wants_up,
          request == RequestActive, "a request for Active after the refusal");

    // In all other formats this layer may not request Retrain
    await(ProtocolRequestUserRetrainForwarded,
          status == StatusActive && asks(now.user, UserRequestRetrain) &&
          asks_at_most(now, UserRequestRetrain) &&
          now.user.status.format == FORMAT_RAW, request == RequestRetrain,
          "a request for Retrain when the user requests it");
    await(ProtocolRequestUserExitForwarded, is_way_down_owed(now),
          request == way_down_of(now.user), "the exit that the user requested");
  endfunction

  local function logic [3:0] way_down_of(user_pins_s user);
    return asks(user, UserRequestDisabled) ? RequestDisabled : RequestLinkReset;
  endfunction

  // Whether an exit is due, which requires a transition from the present state
  local function bit is_way_down_owed(protocol_pins_s now);
    logic [3:0] status = now.fdi.pl_state_sts;
    if (!asks_at_most(now, UserRequestDisabled)) return 0;
    if (asks(now.user, UserRequestDisabled))
      return status inside {StatusReset, StatusActive, StatusActivePmnak,
                            StatusRetrain, StatusLinkReset};
    return asks(now.user, UserRequestLinkReset) &&
           status inside {StatusReset, StatusActive, StatusActivePmnak,
                          StatusRetrain};
  endfunction
endclass
