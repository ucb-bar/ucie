// Software, the remote and the Protocol Layer access the registers at the same
// time
class register_traffic_test extends register_base_test;
  `uvm_component_utils(register_traffic_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_broken_requests();
    return 1;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return register_traffic_sequence::type_id::create("stimulus");
  endfunction
endclass
