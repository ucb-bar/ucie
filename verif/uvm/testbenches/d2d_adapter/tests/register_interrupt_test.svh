// Raises each interrupt with all of its reasons and enables
class register_interrupt_test extends register_base_test;
  `uvm_component_utils(register_interrupt_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_interrupt_sequence stimulus =
        register_interrupt_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
