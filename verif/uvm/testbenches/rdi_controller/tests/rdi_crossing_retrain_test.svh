// Both dies request Retrain at the same time. The remote's request moves RDI to
// Retrain, and its response to our request arrives when RDI already shows
// Retrain. That response must not count for another Retrain, so the next one
// needs its own handshake
class rdi_crossing_retrain_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 20;
  localparam int unsigned SAME_MOMENT = 6;
  localparam int unsigned REST_MOST = 100;

  `uvm_component_utils(rdi_crossing_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one({"answer_after_", status_name(StatusRetrain)});
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (ROUNDS) begin
      enter_active();
      cross_requests();
      enter_active();
      if ($urandom_range(1)) ask_adapter_for(RequestRetrain);
      else ask_from_remote();
      env.m_rdi_agent.link.wait_for_status(StatusRetrain);
    end
    enter_active();
    #DRAIN_TIME;
  endtask

  local task enter_active();
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #($urandom_range(REST_MOST) * CLOCK_PERIOD);
  endtask

  local task cross_requests();
    partner.hold_answers();
    fork
      ask_adapter_for(RequestRetrain);
      begin
        partner.wait_for_request(SidebandMsgLinkMgmtRdiReqRetrain);
        #($urandom_range(SAME_MOMENT) * CLOCK_PERIOD);
        ask_from_remote();
        env.m_rdi_agent.link.wait_for_status(StatusRetrain);
        #($urandom_range(SAME_MOMENT) * CLOCK_PERIOD);
        partner.give_answers();
      end
    join
  endtask

  local task ask_from_remote();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    request.message = SidebandMsgLinkMgmtRdiReqRetrain;
    request.waits_for_response = 0;
    request.start(env.m_remote_agent.sequencer);
  endtask
endclass
