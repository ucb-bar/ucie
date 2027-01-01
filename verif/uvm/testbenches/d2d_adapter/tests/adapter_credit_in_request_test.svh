// Credit for a request of software returns in a request of the remote
class adapter_credit_in_request_test extends adapter_base_test;
  `uvm_component_utils(adapter_credit_in_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_remote_agent_cfg.request_returns_credit = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_credit_in_request_sequence stimulus =
        adapter_credit_in_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
