// Upper Layer enters every state while the Lower Layer changes the state on
// its own. Checks that all words and packets arrive unchanged
class rdi_selftest_random_test extends
    layer_selftest_test #(rdi_agent, rdi_config);
  `uvm_component_utils(rdi_selftest_random_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
