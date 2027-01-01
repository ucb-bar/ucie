// PHY ends a stall long before RDI leaves Active, or stays in Active
class adapter_early_release_test extends adapter_base_test;
  `uvm_component_utils(adapter_early_release_test)

  localparam int unsigned EARLY_PERCENT = 80;
  localparam int unsigned GAP_MOST = 300;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.early_release_percent = EARLY_PERCENT;
    cfg.m_rdi_agent_cfg.early_release_gap.set_range(0, GAP_MOST);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_early_release_sequence::type_id::create("stimulus");
  endfunction
endclass
