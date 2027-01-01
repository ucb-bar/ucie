// Both Adapters make a request in the same clock. The remote's PHY responds
// first and sends its own Adapter's request directly behind, which arrives when
// RDI is already down. The response has determined the RDI state, so the
// request must change nothing, and the next link must come up normally
class rdi_request_behind_answer_test extends rdi_held_answer_test;
  // Longer than any delay in the block, so that a late state change is detected
  localparam int unsigned WATCHED_CLOCKS = 60;

  `uvm_component_utils(rdi_request_behind_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rounds = 24;
    situation_log::expect_one("request_behind_answer");
  endfunction

  protected virtual task react(sideband_msg_e request);
    answer_and_ask_sequence messages;
    state_status_e goal = request == SidebandMsgLinkMgmtRdiReqLinkReset
                              ? StatusLinkReset : StatusDisabled;
    if (!(request inside {SidebandMsgLinkMgmtRdiReqLinkReset,
                          SidebandMsgLinkMgmtRdiReqDisable})) begin
      partner.give_answers();
      return;
    end
    messages = answer_and_ask_sequence::type_id::create("messages");
    messages.answer = answer_to(request);
    messages.request = pick_request();
    messages.link = env.m_rdi_agent.link;
    messages.start(env.m_remote_agent.sequencer);
    if (is_link_down(env.m_rdi_agent.link.status))
      situation_log::note("request_behind_answer");
    else wait (is_link_down(env.m_rdi_agent.link.status));
    partner.forget_requests();
    watch(goal, messages.request);
  endtask

  // Disabled is below LinkReset, so RDI may follow this request
  local function sideband_msg_e pick_request();
    randcase
      2: return SidebandMsgLinkMgmtRdiReqLinkReset;
      2: return SidebandMsgLinkMgmtRdiReqDisable;
      2: return SidebandMsgLinkMgmtRdiReqRetrain;
      1: return SidebandMsgLinkMgmtRdiReqL1;
      1: return SidebandMsgLinkMgmtRdiReqL2;
    endcase
  endfunction

  local task watch(state_status_e goal, sideband_msg_e request);
    bit may_go_on = request == SidebandMsgLinkMgmtRdiReqDisable;
    repeat (WATCHED_CLOCKS) begin
      state_status_e status = state_status_e'(env.m_rdi_agent.link.status);
      if (status != goal && !(may_go_on && status == StatusDisabled)) begin
        `uvm_error("moved_by_late_request", $sformatf(
            "expected %s to stay after %s, actual %s", status_name(goal),
            request.name(), status_name(status)))
        return;
      end
      #CLOCK_PERIOD;
    end
  endtask
endclass
