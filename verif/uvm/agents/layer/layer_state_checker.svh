// Checks the state requests, the changes of state and the conditions for them
class layer_state_checker extends layer_checker;
  `uvm_component_utils(layer_state_checker)

  // Requests since the state was entered. Reset and Retrain only end after
  // a request for NOP followed by one for Active.
  local bit nop_seen;
  local bit active_after_nop;
  local bit active_seen;
  local logic [3:0] entered_from;

  // Active was entered without a request, which is only legal on the way to
  // LinkReset or Disabled
  local bit is_passing;
  local longint unsigned clocks_in_state;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void restart();
    entered_from = StatusReset;
    is_passing = 0;
    forget_requests();
  endfunction

  local function void forget_requests();
    nop_seen = 0;
    active_after_nop = 0;
    active_seen = 0;
    clocks_in_state = 0;
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    check_request(past, now);

    // Request counts from the clock in which it is on the pins together with
    // the old state
    note_request(past.lp_state_req);
    if (now.pl_state_sts != past.pl_state_sts) begin
      check_transition(past, now);
      entered_from = past.pl_state_sts;
      forget_requests();
    end else begin
      clocks_in_state++;
      if (past.pl_state_sts == StatusLinkError && past.lp_linkerror)
        void'(evaluate(LayerLinkErrorHeldWhileRequested, 1));
    end
  endfunction

  local function void note_request(logic [3:0] request);
    if (request == RequestNop) nop_seen = 1;
    if (request == RequestActive) begin
      active_seen = 1;
      active_after_nop |= nop_seen;
    end
  endfunction

  local function void check_request(layer_pins_s past, layer_pins_s now);
    bit is_changed = now.lp_state_req != past.lp_state_req;
    if (is_changed)
      `AGENT_CHECK_RULE(LayerRequestDefined, is_defined_request(now.lp_state_req),
                  ("expected a defined request, actual 0b%04b", now.lp_state_req))
    if (is_changed && past.pl_state_sts == StatusReset &&
        now.pl_state_sts == StatusReset && now.lp_state_req != RequestNop)
      `AGENT_CHECK_RULE(LayerResetRequestFromNop, past.lp_state_req == RequestNop,
                  ("expected NOP before %s in Reset, actual %s",
                   request_name(now.lp_state_req),
                   request_name(past.lp_state_req)))
    if (!requests_power_management(past.lp_state_req)) return;
    if (past.pl_state_sts == StatusActive &&
        now.pl_state_sts == StatusActive)
      `AGENT_CHECK_RULE(LayerPmRequestHeld, !is_changed,
                  ("expected %s until the state resolves, actual %s",
                   request_name(past.lp_state_req),
                   request_name(now.lp_state_req)))
    if (is_changed && past.pl_state_sts == StatusActivePmnak &&
        now.pl_state_sts == StatusActivePmnak)
      `AGENT_CHECK_RULE(LayerPmnakAnsweredWithActive, now.lp_state_req == RequestActive,
                  ("expected RequestActive after PMNAK, actual %s",
                   request_name(now.lp_state_req)))
  endfunction

  local function void check_transition(layer_pins_s past, layer_pins_s now);
    logic [3:0] from = past.pl_state_sts;
    logic [3:0] to = now.pl_state_sts;
    `AGENT_CHECK_RULE(LayerStatusDefined, is_defined_status(to),
                ("expected a defined state, actual 0b%04b", to))
    if (!is_defined_status(to)) return;
    `AGENT_CHECK_RULE(LayerTransitionLegal, is_legal_transition(from, to),
                ("expected a transition the state machine has, actual %s to %s",
                 status_name(from), status_name(to)))
    if (!is_legal_transition(from, to)) return;
    if (is_passing) check_passage(to);
    case (to)
      StatusActive:       check_active_entry(past, now);
      StatusActivePmnak:
        `AGENT_CHECK_RULE(LayerPmnakRequested,
                    requests_power_management(past.lp_state_req) ||
                    requests_power_management(now.lp_state_req),
                    ("expected a PM request before PMNAK, actual %s",
                     request_name(past.lp_state_req)))
      StatusL1:
        `AGENT_CHECK_RULE(LayerPmRequested, past.lp_state_req == RequestL1,
                    ("expected RequestL1 before L1, actual %s",
                     request_name(past.lp_state_req)))
      StatusL2:
        `AGENT_CHECK_RULE(LayerPmRequested, past.lp_state_req == RequestL2,
                    ("expected RequestL2 before L2, actual %s",
                     request_name(past.lp_state_req)))
      default: ;
    endcase
    if (from == StatusLinkError) check_linkerror_exit(past);
  endfunction

  local function void check_passage(logic [3:0] to);
    `AGENT_CHECK_RULE(LayerResetExitRequested,
                to inside {StatusLinkReset, StatusDisabled, StatusLinkError},
                ("expected the way down after an unasked Active, actual %s",
                 status_name(to)))
    is_passing = 0;
  endfunction

  local function void check_active_entry(layer_pins_s past, layer_pins_s now);
    note_request(now.lp_state_req);
    if (past.pl_state_sts == StatusActivePmnak) begin
      `AGENT_CHECK_RULE(LayerPmnakExitRequested, active_seen,
                  ("expected RequestActive before PMNAK ends, actual %s",
                   request_name(past.lp_state_req)))
      return;
    end
    `AGENT_CHECK_RULE(LayerActiveHasPresence, now.pl_inband_pres,
                ("expected pl_inband_pres 1 on entry to Active, actual 0"))
    if (past.pl_state_sts == StatusReset && cfg.may_pass_active &&
        !active_after_nop)
      is_passing = 1;
    else if (past.pl_state_sts == StatusReset)
      `AGENT_CHECK_RULE(LayerResetExitRequested, active_after_nop,
                  ("expected NOP and then Active before Reset ends, actual %s",
                   request_name(past.lp_state_req)))

    // Link may pass through Active on the way to LinkReset or Disabled
    else
      `AGENT_CHECK_RULE(LayerRetrainExitRequested,
                  active_after_nop ||
                  entered_from == StatusL1 && active_seen ||
                  past.lp_state_req inside {RequestLinkReset,
                                              RequestDisabled},
                  ("expected NOP and Active before Retrain ends, actual %s",
                   request_name(past.lp_state_req)))
  endfunction

  local function void check_linkerror_exit(layer_pins_s past);
    `AGENT_CHECK_RULE(LayerLinkErrorHeldWhileRequested, !past.lp_linkerror,
                ("expected LinkError while lp_linkerror is 1, actual exit"))
    if (past.lp_linkerror || cfg.linkerror_residency == 0) return;
    `AGENT_CHECK_RULE(LayerLinkErrorMinResidency,
                clocks_in_state + 1 >= cfg.linkerror_residency,
                ("expected at least %0d clocks in LinkError, actual %0d",
                 cfg.linkerror_residency, clocks_in_state + 1))
  endfunction
endclass
