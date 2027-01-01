// Remote has responded when our side requests LinkError, and LinkError is
// so short that RDI is in Reset when the response arrives. The response belongs
// to no open request at that time. It must not change the RDI state and must
// not count for the next request
class rdi_outlived_answer_test extends rdi_held_answer_test;
  localparam int unsigned RESIDENCY_MOST = 20;
  localparam int unsigned SAME_MOMENT = 40;

  // RDI leaves LinkError soon after TRAINERROR, and the sideband is reset a few
  // clocks later
  localparam int unsigned TRAINERROR_MOST = 600;
  localparam int unsigned LAST_CLOCKS_MOST = 8;
  localparam int unsigned REQUEST_MOST = 10;

  `uvm_component_utils(rdi_outlived_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);

    // Enough to cover each request more than once
    rounds = 40;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    adapter_cfg.request_delay.set_range(0, REQUEST_MOST);
  endfunction

  protected virtual function void choose_timers();
    super.choose_timers();
    adapter_cfg.linkerror_residency = $urandom_range(RESIDENCY_MOST, 1);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.trainerror_delay.set_range(1, TRAINERROR_MOST);
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("answer_to_overtaken_request_refused");
    super.run_stimulus();
  endtask

  protected virtual task react(sideband_msg_e request);
    if (request inside {SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable} &&
        $urandom_range(1)) fail_after_crossing(request);
    else begin
      #($urandom_range(SAME_MOMENT) * CLOCK_PERIOD);
      env.training.report_failure();
    end
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    fork
      ask_adapter_for(RequestActive);
      answer_too_late(request);
    join
  endtask

  // The remote requests the same state, so RDI is down before the remote
  // responds. In LinkError nothing waits for the response
  local task fail_after_crossing(sideband_msg_e request);
    sideband_message_sequence same =
        sideband_message_sequence::type_id::create("same");
    layer_link_error_sequence failure =
        layer_link_error_sequence::type_id::create("failure");
    same.message = request;
    same.waits_for_response = 0;
    same.start(env.m_remote_agent.sequencer);
    wait (is_link_down(env.m_rdi_agent.link.status));
    #($urandom_range(SAME_MOMENT) * CLOCK_PERIOD);
    failure.start(env.m_rdi_agent.sequencer);
  endtask

  // No message of this link arrives once the next one is trained
  local task answer_too_late(sideband_msg_e request);
    int unsigned session = env.m_remote_agent.sequencer.link_session;
    env.m_rdi_agent.link.wait_for_status(StatusReset);
    env.training.waits_for_old_word = 1;
    #($urandom_range(LAST_CLOCKS_MOST) * CLOCK_PERIOD);
    if (env.m_remote_agent.sequencer.link_session == session) begin
      partner.forget_requests();
      answer(request);
    end
    partner.give_answers();
    env.training.waits_for_old_word = 0;
  endtask
endclass
