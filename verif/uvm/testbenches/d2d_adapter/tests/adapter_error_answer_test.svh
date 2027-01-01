// RDI stays in Active for a while after lp_linkerror has risen, and answers of
// the remote still arrive. Software reads the status of the answer
class adapter_error_answer_test extends adapter_base_test;
  // Longer than any answer of the stimulus
  localparam int unsigned EXIT_DELAY_LEAST = 45;
  localparam int unsigned EXIT_DELAY_MOST = 60;

  `uvm_component_utils(adapter_error_answer_test)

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

  protected virtual function adapter_base_sequence create_sequence();
    adapter_error_answer_sequence stimulus =
        adapter_error_answer_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction
endclass
