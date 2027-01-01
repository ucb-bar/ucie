// Remote sends a response to a request that the block never made, as a
// faulty die may do. The block must drop it and accept the messages that follow
class rdi_unasked_response_test extends rdi_controller_test;
  protected sideband_msg_e answer = SidebandMsgLinkMgmtRdiRspPmnak;

  // This is an error of the remote, which its own monitor reports
  local expected_error_catcher remote_fault;

  localparam string REMOTE_FAULT = "sideband_link_response_has_request";
  localparam realtime ANSWER_TIME = 2us;

  `uvm_component_utils(rdi_unasked_response_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_fault = expected_error_catcher::type_id::create("remote_fault");
    remote_fault.expected_id = REMOTE_FAULT;
    uvm_report_cb::add(null, remote_fault);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.refusals.expected_message = answer;
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    rdi_state_sequence wake_up = rdi_state_sequence::type_id::create("wake_up");
    sideband_message_sequence unasked =
        sideband_message_sequence::type_id::create("unasked");
    sideband_message_sequence retrain =
        sideband_message_sequence::type_id::create("retrain");
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    wake_up.goal = RequestActive;
    wake_up.start(env.m_rdi_agent.sequencer);
    unasked.message = answer;
    unasked.start(env.m_remote_agent.sequencer);
    retrain.message = SidebandMsgLinkMgmtRdiReqRetrain;
    fork
      retrain.start(env.m_remote_agent.sequencer);
    join_none
    #ANSWER_TIME;
    if (retrain.response == null)
      `uvm_error("sideband_blocked",
                 {"expected a response to the remote's Retrain, actual none in ",
                  status_name(env.m_rdi_agent.link.status)})
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (!remote_fault.caught.is_on())
      `uvm_error("not_caught", {"expected ", REMOTE_FAULT, ", actual none"})
  endfunction
endclass
