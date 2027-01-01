// Link ends with a reset of the controller, and Link Status and the interrupt
// have to show it
class register_reset_event_test extends register_base_test;
  // Software has read both registers before the link is up again
  localparam int unsigned TRAINING_LEAST = 600;
  localparam int unsigned TRAINING_MOST = 1200;

  `uvm_component_utils(register_reset_event_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void set_training_delay(random_delay delay);
    delay.set_range(TRAINING_LEAST, TRAINING_MOST);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_reset_event_sequence stimulus =
        register_reset_event_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    adapter_registers_env registers_env;
    int unsigned changes;
    int unsigned interrupts;
    super.check_phase(phase);
    if (!$cast(registers_env, env))
      `uvm_fatal("environment", "not the one with registers")
    changes = registers_env.status_checker.resets_logged;
    interrupts = registers_env.interrupt_judge.reset_events;
    `uvm_info("reset_events", $sformatf("%0d changes and %0d interrupts",
                                        changes, interrupts), UVM_LOW)
    if (changes == 0 || interrupts == 0)
      `uvm_error("reset_events",
                 "expected a change and an interrupt after a reset")
  endfunction
endclass
