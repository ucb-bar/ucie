// Protocol Layer changes its request in Reset, before RDI follows or while
// it does
class adapter_changed_exit_test extends adapter_base_test;
  `uvm_component_utils(adapter_changed_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.holds_start = 1;

    // Sequence chooses the clocks between the two requests
    cfg.m_fdi_agent_cfg.request_delay.set_range(0, 0);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_changed_exit_sequence stimulus =
        adapter_changed_exit_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
