// Remote accesses registers while the sideband is busy, and each answer has
// to arrive in time
class adapter_remote_access_test extends adapter_base_test;
  `uvm_component_utils(adapter_remote_access_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_broken_requests();
    return 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_remote_access_sequence stimulus =
        adapter_remote_access_sequence::type_id::create("stimulus");
    stimulus.may_write = cfg.plays_registers;
    return stimulus;
  endfunction
endclass
