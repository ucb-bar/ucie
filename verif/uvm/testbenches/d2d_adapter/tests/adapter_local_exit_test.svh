// The Protocol Layer requests LinkReset or Disabled with RDI in Reset, mostly
// without a training
class adapter_local_exit_test extends adapter_base_test;
  `uvm_component_utils(adapter_local_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.holds_start = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_local_exit_sequence stimulus =
        adapter_local_exit_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
