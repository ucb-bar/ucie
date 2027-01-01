// Parameter exchange fails in the clocks in which the PHY takes the link
// down
class register_failure_at_exit_test extends register_base_test;
  `uvm_component_utils(register_failure_at_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return register_failure_at_exit_sequence::type_id::create("stimulus");
  endfunction
endclass
