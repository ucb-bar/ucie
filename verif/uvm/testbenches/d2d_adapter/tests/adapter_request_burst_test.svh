// Several requests of the remote wait for their answers at the same time
class adapter_request_burst_test extends adapter_base_test;
  `uvm_component_utils(adapter_request_burst_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // PHY withholds the refusal of a PM request without a limit, so its time
  // isn't checked here
  protected virtual function void configure();
    super.configure();
    cfg.pm_answer_limit = 1s;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_request_burst_sequence stimulus =
        adapter_request_burst_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.link_checker = env.link_checker;
    return stimulus;
  endfunction
endclass
