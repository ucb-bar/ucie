// RDI stays in Active for up to a few hundred clocks after lp_linkerror has
// risen. No new access of software may be sent to the remote in that time
class adapter_error_request_test extends adapter_base_test;
  localparam int unsigned EXIT_DELAY_LEAST = 50;
  localparam int unsigned EXIT_DELAY_MOST = 400;

  `uvm_component_utils(adapter_error_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.transition_delay.set_range(EXIT_DELAY_LEAST, EXIT_DELAY_MOST);
    cfg.m_remote_agent_cfg.silent_percent = 0;
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);

    // One timeout is enough for the log
    env.m_adapter_register_agent.driver.access_threshold = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_error_request_sequence stimulus =
        adapter_error_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction
endclass
