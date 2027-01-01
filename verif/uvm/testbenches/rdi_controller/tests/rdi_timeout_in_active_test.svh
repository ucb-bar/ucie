// Training reaches its timeout when RDI is already in Active. The PHY then
// closes the mainband one clock before it requests LinkError
class rdi_timeout_in_active_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 20;

  `uvm_component_utils(rdi_timeout_in_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    env.training.failed_trainings_percent = 0;
  endfunction

  virtual task run_stimulus();
    layer_link_status rdi = env.m_rdi_agent.link;
    situation_log::expect_one("timeout_in_active");
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    env.training.times_out_in_active = 1;
    repeat (ROUNDS) begin
      ask_adapter_for(RequestActive, 1);
      rdi.wait_for_status(StatusLinkError);
      wait (rdi.status != StatusLinkError);
    end
    env.training.times_out_in_active = 0;
    ask_adapter_for(RequestActive, 1);
    rdi.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask
endclass
