// Registers don't answer, and the messages of the remote must not wait for
// them
class adapter_slow_registers_test extends adapter_base_test;
  `uvm_component_utils(adapter_slow_registers_test)

  // New link needs a training, an exchange and a handshake
  localparam int unsigned ANSWERS_MOST = 30;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // They couldn't be answered in time, which would be an error of the testbench
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function int unsigned slow_percent();
    return 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_slow_registers_sequence stimulus =
        adapter_slow_registers_sequence::type_id::create("stimulus");
    if (env.m_register_target_agent == null)
      `uvm_fatal("no_target", "the registers of this design can't be held")
    stimulus.shows_scenes = 1;
    stimulus.registers = env.m_register_target_agent.driver;
    stimulus.hold_most = ANSWERS_MOST * cfg.answer_limit;
    return stimulus;
  endfunction
endclass
