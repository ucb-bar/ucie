// Software resets the link with all of its registers in use
class register_link_reset_test extends register_base_test;
  `uvm_component_utils(register_link_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_link_reset_sequence::expect_each();
    return create_link_reset_sequence();
  endfunction
endclass
