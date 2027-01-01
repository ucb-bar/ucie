// Requests of the remote that arrive in RDI states that random runs rarely
// combine with them. It requests Active when our Adapter has just moved the
// trained link to LinkReset or Disabled, and Retrain while RDI is still in
// Reset
class rdi_late_active_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 8;

  // Longer than a message, so that another one can arrive before the response
  localparam int unsigned ANSWER_LEAST = 300;
  localparam int unsigned ANSWER_MOST = 600;

  `uvm_component_utils(rdi_late_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_cfg.response_delay.set_range(ANSWER_LEAST, ANSWER_MOST);
  endfunction

  // Remote detects the lost link only in TRAINERROR
  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    env.training.is_loss_hidden = 1;
    env.training.trainerror_delay.set_range(HANDSHAKE_TIMEOUT / 4,
                                            HANDSHAKE_TIMEOUT / 2);
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one({"active_requested_in_",
                               status_name(StatusDisabled)});
    situation_log::expect_one({"active_requested_in_",
                               status_name(StatusLinkReset)});
    situation_log::expect_one("retrain_requested_in_reset");
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    repeat (ROUNDS) begin
      leave_before_active(RequestDisabled, StatusDisabled);
      leave_before_active(RequestLinkReset, StatusLinkReset);
      retrain_before_active();
    end
    #DRAIN_TIME;
  endtask

  local task train_again();
    ask_adapter_for(RequestLinkReset);
    env.m_rdi_agent.link.wait_for_status(StatusLinkReset);
  endtask

  local task leave_before_active(state_request_e goal, state_status_e status);
    train_again();
    partner.is_left_to_test = 1;
    fork
      ask_adapter_for(RequestActive);
    join_none
    env.training.wait_for_bring_up();
    ask_adapter_for(goal);

    // Our own Active request may already have been sent, and without a response
    // it ends in a timeout
    wait (env.m_rdi_agent.link.status inside {status, StatusLinkError});
    partner.is_left_to_test = 0;
    if (env.m_rdi_agent.link.status == status) ask_from_old_link(status);
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
  endtask

  // Remote can send requests only while the sideband is up
  local task ask_from_old_link(state_status_e status);
    fork begin
      fork
        begin
          partner.bring(SidebandMsgLinkMgmtRdiReqActive);
          if (env.m_rdi_agent.link.status == status)
            situation_log::note({"active_requested_in_", status_name(status)});
        end
        wait (!env.m_rdi_agent.link.is_present);
      join_any
      disable fork;
    end join
  endtask

  // Our Adapter changes its request after our response has been sent. The
  // remote still reaches Active and requests a Retrain before it responds to
  // our exit request, so RDI is still in Reset
  local task retrain_before_active();
    train_again();
    fork
      ask_adapter_for(RequestActive);
    join_none
    partner.wait_for_first_answer();
    fork
      ask_adapter_for($urandom_range(1) ? RequestLinkReset
                                        : RequestDisabled);
      retrain_from_remote();
    join
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
  endtask

  local task retrain_from_remote();
    layer_link_status link = env.m_rdi_agent.link;
    bit is_up;
    fork begin
      fork
        begin
          partner.wait_for_active();
          is_up = 1;
        end
        wait (link.status inside {StatusLinkReset, StatusDisabled,
                                  StatusLinkError});
      join_any
      disable fork;
    end join
    if (!is_up) return;
    #MESSAGE_TIME;
    if (link.status == StatusReset)
      situation_log::note("retrain_requested_in_reset");
    remote.ask_from_active(SidebandMsgLinkMgmtRdiReqRetrain);
  endtask
endclass
