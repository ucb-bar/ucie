// Writes single bytes of each register, from every side
class register_byte_enable_test extends register_base_test;
  `uvm_component_utils(register_byte_enable_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return register_byte_enable_sequence::type_id::create("stimulus");
  endfunction
endclass
