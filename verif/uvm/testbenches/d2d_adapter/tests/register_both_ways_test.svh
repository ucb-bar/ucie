// Remote and the Protocol Layer access every built register, and each
// access has to be answered
class register_both_ways_test extends register_base_test;
  `uvm_component_utils(register_both_ways_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    adapter_registers_env registers_env;
    super.end_of_elaboration_phase(phase);
    if (!$cast(registers_env, env))
      `uvm_fatal("factory", "expected an environment with registers")
    registers_env.answer_judge.wants_all = 1;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return register_both_ways_sequence::type_id::create("stimulus");
  endfunction
endclass
