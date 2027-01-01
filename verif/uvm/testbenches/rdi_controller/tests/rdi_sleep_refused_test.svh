// Remote repeats its PM requests, often with a Retrain by either die in
// between. The block must refuse every request
class rdi_sleep_refused_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned RETRAIN_PERCENT = 60;
  localparam int unsigned DELAY_MOST = 1800;

  `uvm_component_utils(rdi_sleep_refused_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    rdi_state_sequence wake_up = rdi_state_sequence::type_id::create("wake_up");
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    wake_up.goal = RequestActive;
    wake_up.start(env.m_rdi_agent.sequencer);
    repeat (ROUNDS) begin
      wait_a_while();

      // Response to the remote's Active request reaches it later than RDI
      // is Active here, and the remote can't send a PM request before that
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      fork
        ask($urandom_range(1) ? SidebandMsgLinkMgmtRdiReqL1 : SidebandMsgLinkMgmtRdiReqL2);
        if (happens(RETRAIN_PERCENT)) begin
          wait_a_while();
          retrain();
        end
      join
    end
    #DRAIN_TIME;
  endtask

  local task retrain();
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    if ($urandom_range(1)) begin
      ask(SidebandMsgLinkMgmtRdiReqRetrain);
      return;
    end
    change.goal = RequestRetrain;
    change.start(env.m_rdi_agent.sequencer);
    change.goal = RequestActive;
    change.start(env.m_rdi_agent.sequencer);
  endtask

  local task ask(sideband_msg_e message);
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    request.message = message;
    request.start(env.m_remote_agent.sequencer);
  endtask

  local task wait_a_while();
    #($urandom_range(DELAY_MOST) * 1ns);
  endtask
endclass
