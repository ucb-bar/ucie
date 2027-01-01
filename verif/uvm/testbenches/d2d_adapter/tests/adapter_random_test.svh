// All neighbors of the Adapter change the state at random, with words in both
// directions and register accesses
class adapter_random_test extends adapter_base_test;
  // Some trainings fail after they have shown a link
  localparam int unsigned LOST_LINK_PERCENT = 10;

  `uvm_component_utils(adapter_random_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit may_wait_for_ever();
    return 1;
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.presence_lost_in_reset_percent = lost_link_percent();
    cfg.m_rdi_agent_cfg.presence_lost_in_retrain_percent = lost_link_percent();
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.remote_adapter.partner.changes_unused_capabilities = 1;
  endfunction

  protected virtual function int unsigned lost_link_percent();
    return LOST_LINK_PERCENT;
  endfunction

  protected virtual function bit has_broken_requests();
    return 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_random_sequence stimulus =
        adapter_random_sequence::type_id::create("stimulus");
    stimulus.may_write = cfg.plays_registers;
    return stimulus;
  endfunction
endclass
