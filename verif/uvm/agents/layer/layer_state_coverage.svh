// Covers the changes of state and what caused them
class layer_state_coverage extends uvm_subscriber #(layer_event);
  `uvm_component_utils(layer_state_coverage)

  local layer_pins_s past;
  local layer_pins_s now;
  local bit is_requested;

  // Request of the Upper Layer as the link entered Reset. In the last case
  // the request for Active rises together with Reset, so it can't be the cause.
  typedef enum int {
    ResetRequestNone, ResetRequestActive, ResetRequestOther, ResetRequestActiveInSameClock
  } reset_request_e;

  covergroup transitions;
    option.per_instance = 1;
    option.comment = "state machine arcs without L1 and L2";
    arc: coverpoint {past.pl_state_sts, now.pl_state_sts} {
      bins reset_to_active = {{StatusReset, StatusActive}};
      bins reset_to_linkreset = {{StatusReset, StatusLinkReset}};
      bins reset_to_disabled = {{StatusReset, StatusDisabled}};
      bins reset_to_linkerror = {{StatusReset, StatusLinkError}};
      bins active_to_pmnak = {{StatusActive, StatusActivePmnak}};
      bins active_to_retrain = {{StatusActive, StatusRetrain}};
      bins active_to_linkreset = {{StatusActive, StatusLinkReset}};
      bins active_to_disabled = {{StatusActive, StatusDisabled}};
      bins active_to_linkerror = {{StatusActive, StatusLinkError}};
      bins pmnak_to_active = {{StatusActivePmnak, StatusActive}};
      bins pmnak_to_retrain = {{StatusActivePmnak, StatusRetrain}};
      bins pmnak_to_linkreset = {{StatusActivePmnak, StatusLinkReset}};
      bins pmnak_to_disabled = {{StatusActivePmnak, StatusDisabled}};
      bins pmnak_to_linkerror = {{StatusActivePmnak, StatusLinkError}};
      bins retrain_to_active = {{StatusRetrain, StatusActive}};
      bins retrain_to_linkreset = {{StatusRetrain, StatusLinkReset}};
      bins retrain_to_disabled = {{StatusRetrain, StatusDisabled}};
      bins retrain_to_linkerror = {{StatusRetrain, StatusLinkError}};
      bins linkreset_to_reset = {{StatusLinkReset, StatusReset}};
      bins linkreset_to_disabled = {{StatusLinkReset, StatusDisabled}};
      bins linkreset_to_linkerror = {{StatusLinkReset, StatusLinkError}};
      bins disabled_to_reset = {{StatusDisabled, StatusReset}};
      bins disabled_to_linkerror = {{StatusDisabled, StatusLinkError}};
      bins linkerror_to_reset = {{StatusLinkError, StatusReset}};
    }
  endgroup

  covergroup causes;
    option.per_instance = 1;
    option.comment = "changes by request and by the link itself";
    destination: coverpoint now.pl_state_sts {
      bins retrain = {StatusRetrain};
      bins linkreset = {StatusLinkReset};
      bins disabled = {StatusDisabled};
      bins linkerror = {StatusLinkError};
    }
    is_requested: coverpoint is_requested;
    destination_by_cause: cross destination, is_requested;
  endgroup

  covergroup ways_to_reset with function sample(reset_request_e request_seen);
    option.per_instance = 1;
    option.comment = "to Reset by request, and by the Lower Layer itself";
    left: coverpoint past.pl_state_sts {
      bins states[] = {StatusLinkReset, StatusDisabled, StatusLinkError};
    }
    request: coverpoint request_seen;
    way: cross left, request;
  endgroup

  covergroup requests;
    option.per_instance = 1;
    option.comment = "requests that count in each state";
    request_in_state: coverpoint {now.pl_state_sts, now.lp_state_req} {
      bins active_in_reset = {{StatusReset, RequestActive}};
      bins linkreset_in_reset = {{StatusReset, RequestLinkReset}};
      bins disabled_in_reset = {{StatusReset, RequestDisabled}};
      bins l1_in_active = {{StatusActive, RequestL1}};
      bins l2_in_active = {{StatusActive, RequestL2}};
      bins retrain_in_active = {{StatusActive, RequestRetrain}};
      bins linkreset_in_active = {{StatusActive, RequestLinkReset}};
      bins disabled_in_active = {{StatusActive, RequestDisabled}};
      bins active_in_pmnak = {{StatusActivePmnak, RequestActive}};
      bins active_in_retrain = {{StatusRetrain, RequestActive}};
      bins linkreset_in_retrain = {{StatusRetrain, RequestLinkReset}};
      bins disabled_in_retrain = {{StatusRetrain, RequestDisabled}};
      bins active_in_linkreset = {{StatusLinkReset, RequestActive}};
      bins disabled_in_linkreset = {{StatusLinkReset, RequestDisabled}};
      bins active_in_disabled = {{StatusDisabled, RequestActive}};
      bins active_in_linkerror = {{StatusLinkError, RequestActive}};
    }
  endgroup

  covergroup link_errors;
    option.per_instance = 1;
    option.comment = "lp_linkerror counts in every state";
    raised_in: coverpoint now.pl_state_sts {
      bins states[] = {StatusReset, StatusActive, StatusActivePmnak,
                       StatusRetrain, StatusLinkReset, StatusDisabled,
                       StatusLinkError};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    transitions = new();
    causes = new();
    ways_to_reset = new();
    requests = new();
    link_errors = new();
  endfunction

  virtual function void write(layer_event t);
    past = t.past;
    now = t.now;
    case (t.kind)
      LayerEventStatusChanged: begin
        is_requested = asks_for(now.pl_state_sts);
        transitions.sample();
        causes.sample();
        if (now.pl_state_sts == StatusReset)
          ways_to_reset.sample(find_reset_request());
      end
      LayerEventRequestChanged:  requests.sample();
      LayerEventLinkErrorRaised: link_errors.sample();
      default:                   ;
    endcase
  endfunction

  local function reset_request_e find_reset_request();
    if (past.lp_state_req == RequestActive) return ResetRequestActive;
    if (now.lp_state_req == RequestActive) return ResetRequestActiveInSameClock;
    return past.lp_state_req == RequestNop ? ResetRequestNone : ResetRequestOther;
  endfunction

  local function bit asks_for(logic [3:0] status);
    if (status == StatusLinkError) return past.lp_linkerror;

    // Request for Active moves a link that is down to Reset
    if (status == StatusReset) return past.lp_state_req == RequestActive;
    return past.lp_state_req == status;
  endfunction
endclass
