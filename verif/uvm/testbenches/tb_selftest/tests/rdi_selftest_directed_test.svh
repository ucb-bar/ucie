// Runs each of the small sequences once, and checks the state that each state
// change reaches
class rdi_selftest_directed_test extends
    layer_selftest_directed_test #(rdi_agent, rdi_config);
  `uvm_component_utils(rdi_selftest_directed_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
