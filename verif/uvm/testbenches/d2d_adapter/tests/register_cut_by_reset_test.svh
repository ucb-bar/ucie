// Reset of the controller ends a Retrain, and Link Status and the interrupt
// have to show the result
class register_cut_by_reset_test extends register_base_test;
  // Software has read both registers before the link is up again
  localparam int unsigned TRAINING_LEAST = 600;
  localparam int unsigned TRAINING_MOST = 1200;

  `uvm_component_utils(register_cut_by_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void set_training_delay(random_delay delay);
    delay.set_range(TRAINING_LEAST, TRAINING_MOST);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_cut_by_reset_sequence stimulus =
        register_cut_by_reset_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    register_cut_by_reset_sequence::expect_each();
    return stimulus;
  endfunction
endclass
