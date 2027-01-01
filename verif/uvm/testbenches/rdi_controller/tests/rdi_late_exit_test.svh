// The remote requests LinkReset or Disabled a few clocks before the sideband is
// reset. RDI is in Reset with a newly trained link, or in LinkReset because our
// Adapter requested it. RDI must follow the request, with or without a sent
// response
class rdi_late_exit_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 16;

  // Includes the reset of the sideband and the Adapter's clock
  localparam realtime FOLLOW_LIMIT = 5us;

  // Our own Active request must not reach its timeout before the link is lost
  localparam int unsigned LOSS_MOST = 200;

  `uvm_component_utils(rdi_late_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    env.training.trainerror_delay.set_range(1, LOSS_MOST);
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("cut_off_in_reset");
    situation_log::expect_one("cut_off_in_link_reset");
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    ask_adapter_for(RequestActive);
    repeat (ROUNDS) begin
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      go_down_twice($urandom_range(1) ? SidebandMsgLinkMgmtRdiReqLinkReset
                                      : SidebandMsgLinkMgmtRdiReqDisable);
    end
    #DRAIN_TIME;
  endtask

  // First from LinkReset, and on the next link from Reset with the given
  // request. The Adapter returns to Active on the link after that
  local task go_down_twice(sideband_msg_e request);
    bit asks_early = $urandom_range(1);
    env.training.last_words = SidebandMsgLinkMgmtRdiReqDisable;
    env.training.bring_up_ends_with = request;
    ask_adapter_for(RequestLinkReset);
    env.m_rdi_agent.link.wait_for_status(StatusLinkReset);
    fork
      begin
        // Next request of the Adapter may come at any time and has no
        // higher priority
        if (!asks_early) env.m_rdi_agent.link.wait_for_status(StatusDisabled);
        ask_adapter_for(RequestActive);
      end
      begin
        follow(SidebandMsgLinkMgmtRdiReqDisable, "cut_off_in_link_reset");
        wait (env.training.bring_up_ends_with == SidebandMsgUndefined);
        follow(request, "cut_off_in_reset");
      end
    join
  endtask

  // RDI may reach the state before the last request of the remote has ended
  local task follow(sideband_msg_e request, string name);
    int unsigned answers = partner.exits_answered;
    state_status_e goal = request == SidebandMsgLinkMgmtRdiReqDisable ?
                          StatusDisabled : StatusLinkReset;
    wait (env.training.last_words == SidebandMsgUndefined);
    fork begin
      fork
        env.m_rdi_agent.link.wait_for_status(goal);
        begin
          #FOLLOW_LIMIT;
          `uvm_fatal("not_followed", $sformatf(
              "expected %s after the remote's request, actual %s",
              status_name(goal), status_name(env.m_rdi_agent.link.status)))
        end
      join_any
      disable fork;
    end join
    if (partner.exits_answered == answers) situation_log::note(name);
  endtask
endclass
