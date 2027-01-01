// Software writes Resume Training in and between pauses. Each write may only
// end the pause in which it occurs
class register_pause_test extends register_base_test;
  `uvm_component_utils(register_pause_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_base_sequence stimulus = create_pause_sequence();
    register_pause_sequence::expect_each();
    stimulus.shows_scenes = 1;
    return stimulus;
  endfunction
endclass
