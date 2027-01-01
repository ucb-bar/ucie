// Protocol Layer stays in Active.PMNAK for a while, and each other event
// that can end this state occurs
class adapter_refused_sleep_test extends adapter_base_test;
  localparam int unsigned STAY_MOST = 400;

  `uvm_component_utils(adapter_refused_sleep_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_fdi_agent_cfg.refusal_delay.set_range(0, STAY_MOST);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_refused_sleep_sequence stimulus =
        adapter_refused_sleep_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.only_reads = !cfg.plays_registers;
    return stimulus;
  endfunction
endclass
