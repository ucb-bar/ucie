// Both sides request a power management state, which this die still refuses.
// Its Protocol Layer waits before it requests Active again
class adapter_both_sleep_test extends adapter_base_test;
  localparam int unsigned STAY_MOST = 3000;

  `uvm_component_utils(adapter_both_sleep_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_fdi_agent_cfg.refusal_delay.set_range(0, STAY_MOST);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.remote_adapter.partner.grants_sleep = $urandom_range(1);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_both_sleep_sequence::type_id::create("stimulus");
  endfunction
endclass
