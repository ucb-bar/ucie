// Software changes the severity of an error in the clocks in which the error
// occurs
class register_severity_race_test extends register_base_test;
  `uvm_component_utils(register_severity_race_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_severity_race_sequence stimulus =
        register_severity_race_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
