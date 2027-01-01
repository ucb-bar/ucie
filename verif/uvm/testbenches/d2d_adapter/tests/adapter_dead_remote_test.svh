// The remote answers no register request and returns no credit
class adapter_dead_remote_test extends adapter_base_test;
  `uvm_component_utils(adapter_dead_remote_test)

  localparam int unsigned DEAD_PERCENT = 100;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_remote_agent_cfg.silent_percent = DEAD_PERCENT;
    cfg.m_remote_agent_cfg.withholds_credits = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_mailbox_sequence stimulus =
        adapter_mailbox_sequence::type_id::create("stimulus");
    stimulus.only_good_requests = 1;
    stimulus.only_reads = !cfg.plays_registers;
    return stimulus;
  endfunction
endclass
