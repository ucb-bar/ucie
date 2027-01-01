// Software starts the training by its bit in Link Control
class register_training_start_test extends register_base_test;
  `uvm_component_utils(register_training_start_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_base_sequence stimulus = create_training_start_sequence();
    stimulus.shows_scenes = 1;
    return stimulus;
  endfunction
endclass
