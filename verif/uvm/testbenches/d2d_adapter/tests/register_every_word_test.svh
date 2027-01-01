// Accesses every word of the block for the Adapter and the PHY, also those of
// parts that this design doesn't have
class register_every_word_test extends register_base_test;
  `uvm_component_utils(register_every_word_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_every_word_sequence stimulus =
        register_every_word_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
