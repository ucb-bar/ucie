// RDI stays in Active for up to a few hundred clocks after lp_linkerror has
// risen, while software continues to use the mailbox
class register_error_request_test extends register_base_test;
  localparam int unsigned EXIT_DELAY_LEAST = 100;
  localparam int unsigned EXIT_DELAY_MOST = 400;

  `uvm_component_utils(register_error_request_test)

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

  protected virtual function register_base_sequence create_register_sequence();
    register_error_request_sequence stimulus =
        register_error_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction
endclass
