// Software and the remote write the mailbox registers at the same time. The
// next access has to use the values that the registers show after that
class register_two_writers_test extends register_base_test;
  `uvm_component_utils(register_two_writers_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_two_writers_sequence stimulus =
        register_two_writers_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
