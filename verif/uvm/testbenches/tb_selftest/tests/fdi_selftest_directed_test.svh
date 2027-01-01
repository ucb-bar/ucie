// Runs each of the small sequences once, and checks the state that each state
// change reaches
class fdi_selftest_directed_test extends
    layer_selftest_directed_test #(fdi_agent, fdi_config);
  `uvm_component_utils(fdi_selftest_directed_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
