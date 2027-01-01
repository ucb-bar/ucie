// Width test with a remote that reduces the width of its whole Transmitter
// as soon as the design reports a narrower width. Such a remote needs one round
// less
class early_width_test extends width_test;
  `uvm_component_utils(early_width_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.narrows_at_once = 1;
  endfunction
endclass
