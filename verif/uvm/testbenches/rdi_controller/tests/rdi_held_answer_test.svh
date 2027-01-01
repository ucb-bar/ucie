// The Adapter requests one state after another, and the remote doesn't respond
// to the block's request for it. The derived test defines what happens next
virtual class rdi_held_answer_test extends rdi_controller_test;
  protected int unsigned rounds = 8;

  // Enough for a message to arrive before the timeout
  localparam int unsigned CROSSING_TIME = 400;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    // Remote responds late on purpose
    remote_cfg.remote_may_be_late = 1;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (rounds) begin
      ask_adapter_for(RequestActive);
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      randcase
        2: try_request(RequestRetrain, SidebandMsgLinkMgmtRdiReqRetrain);
        2: try_request(RequestLinkReset, SidebandMsgLinkMgmtRdiReqLinkReset);
        2: try_request(RequestDisabled, SidebandMsgLinkMgmtRdiReqDisable);
        may_ask_for_sleep(): try_request(RequestL1, SidebandMsgLinkMgmtRdiReqL1);
        may_ask_for_sleep(): try_request(RequestL2, SidebandMsgLinkMgmtRdiReqL2);
        3: begin
          // Exit from a Retrain that the remote has agreed to
          ask_adapter_for(RequestRetrain);
          try_request(RequestActive, SidebandMsgLinkMgmtRdiReqActive);
        end
      endcase
    end
    #DRAIN_TIME;
  endtask

  local task try_request(state_request_e goal, sideband_msg_e request);
    partner.hold_answers();
    fork
      ask_adapter_for(goal);
      begin
        bit is_sent;
        wait_for_request(request, is_sent);
        if (is_sent) react(request);
        else partner.give_answers();
      end
    join
  endtask

  // An earlier request of the remote may take the link down first, and then RDI
  // follows the Adapter without a message to the remote
  local task wait_for_request(sideband_msg_e request, output bit is_sent);
    bit has_left;
    fork begin
      fork
        begin
          partner.wait_for_request(request);
          has_left = 1;
        end
        wait (is_link_down(env.m_rdi_agent.link.status));
      join_any
      disable fork;
    end join
    is_sent = has_left;
  endtask

  // Implementation must let the remote respond again at the end
  pure virtual protected task react(sideband_msg_e request);

  protected task wait_within_timeout();
    #($urandom_range(handshake_timeout - CROSSING_TIME) * CLOCK_PERIOD);
  endtask

  protected task fail_link();
    env.training.report_failure();
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);
  endtask

  protected task answer(sideband_msg_e request);
    sideband_message_sequence response =
        sideband_message_sequence::type_id::create("response");
    response.message = answer_to(request);
    response.start(env.m_remote_agent.sequencer);
  endtask

  protected task stall(sideband_msg_e request);
    sideband_stall_sequence response =
        sideband_stall_sequence::type_id::create("response");
    response.message = answer_to(request);
    response.start(env.m_remote_agent.sequencer);
  endtask

  // Every PM request is refused
  protected function sideband_msg_e answer_to(sideband_msg_e request);
    sideband_message_table messages = sideband_message_table::get();
    return messages.asks_for_sleep(request) ? SidebandMsgLinkMgmtRdiRspPmnak
                                            : messages.response_to(request);
  endfunction
endclass
