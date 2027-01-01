// Local Adapter requests LinkReset or Disabled with RDI still in Reset. If
// the design's request for Active is pending, the request for the other state
// has to wait for the remote's response, because only one may be pending at a
// time. The design sends it after that response, through Active or directly.
// Without a request for Active the design sends it immediately. RDI enters the
// state once the remote has responded, and must not enter LinkError
class late_exit_test extends overtaken_request_test;
  localparam int unsigned ROUNDS = 8;

  // From the request for the other state to the remote's response
  localparam int unsigned ANSWER_NS_MOST = 10000;

  // Long enough to show that the design sends no request on its own
  localparam int unsigned QUIET_NS_MOST = 1000;

  `uvm_component_utils(late_exit_test)

  covergroup late_exits with function sample(
      state_status_e wanted, bit is_active_open, bit continues_through_active);
    option.per_instance = 1;
    option.comment = "RDI-SM-01, another state requested while still in Reset";
    asked: coverpoint wanted {
      bins states[] = {StatusLinkReset, StatusDisabled};
    }
    over_active: coverpoint is_active_open;
    both: cross asked, over_active;
    way: coverpoint continues_through_active;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    late_exits = new();
  endfunction

  protected virtual task run_races();
    for (int unsigned i = 0; i < ROUNDS; i++) begin
      overtaking_event_e exit = i[0] ? OvertakingEventLocalDisabled : OvertakingEventLocalLinkReset;
      bit is_active_open = i[1];
      if (is_active_open) overtake(OvertakenReqActive, exit);
      else leave_unasked(exit);
      judge_exit(exit, is_active_open);
      bring_up_link();
      exchange_data();
    end
  endtask

  // Link trains, and RDI stays in Reset without a request for Active
  local task leave_unasked(overtaking_event_e exit);
    end_link();
    leave_to_reset();
    start_training();
    wait (control_vif.link_state === LINKINIT_CODE);
    #($urandom_range(QUIET_NS_MOST) * 1ns);
    watch.start_over();
    end_by(exit);
  endtask

  // Remote responds after a delay
  protected virtual task await_moment();
    super.await_moment();
    fork
      begin
        #($urandom_range(ANSWER_NS_MOST) * 1ns);
        hold_back(0);
      end
    join_none
  endtask

  local function void judge_exit(overtaking_event_e exit, bit is_active_open);
    state_status_e wanted = status_of(exit);
    sideband_msg_e request = request_of(exit);
    sideband_msg_e answer = exit == OvertakingEventLocalDisabled ?
        SidebandMsgLinkMgmtRdiRspDisable : SidebandMsgLinkMgmtRdiRspLinkReset;
    late_exits.sample(wanted, is_active_open,
                      watch.has_shown_state(StatusActive));
    `uvm_info("late_exit", $sformatf(
        "%s, Active requested 0b%0b, passed through Active 0b%0b", wanted.name(),
        is_active_open, watch.has_shown_state(StatusActive)), UVM_LOW)
    if (!watch.has_answered(request) ||
        !watch.was_requested_before(answer, wanted) ||
        watch.has_shown_state(StatusLinkError))
      `uvm_error("local_exit_taken", $sformatf(
          {"expected the design's request, the response, %s and no LinkError, actual ",
           "request 0b%0b, state after its response 0b%0b, LinkError 0b%0b"},
          wanted.name(), watch.has_answered(request),
          watch.was_requested_before(answer, wanted),
          watch.has_shown_state(StatusLinkError)))
    if (is_active_open &&
        watch.was_sent_before(request, SidebandMsgLinkMgmtRdiRspActive))
      `uvm_error("local_exit_waits", $sformatf(
          "expected %s after the response for Active, actual before it",
          request.name()))
  endfunction
endclass
