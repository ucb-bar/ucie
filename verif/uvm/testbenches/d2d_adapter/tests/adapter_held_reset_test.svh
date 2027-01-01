// Software holds the reset of the Link for longer than a register access may
// wait, while the remote continues
class adapter_held_reset_test extends adapter_base_test;
  `uvm_component_utils(adapter_held_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_held_reset_sequence stimulus =
        adapter_held_reset_sequence::type_id::create("stimulus");
    stimulus.timeout_cycles = timeout_cycles;
    stimulus.may_write = cfg.plays_registers;
    return stimulus;
  endfunction
endclass
