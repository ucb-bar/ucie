// Remote releases Valid with the last UI of its pattern in REPAIRVAL, so
// the design samples random values there while the clock runs its postamble
class valid_release_test extends initialization_test;
  `uvm_component_utils(valid_release_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.holds_valid_after_pattern = 0;
  endfunction
endclass
