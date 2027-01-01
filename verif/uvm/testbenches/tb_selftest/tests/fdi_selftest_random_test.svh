// Upper Layer enters every state while the Lower Layer changes the state on
// its own. Checks that all words and packets arrive unchanged
class fdi_selftest_random_test extends
    layer_selftest_test #(fdi_agent, fdi_config);
  `uvm_component_utils(fdi_selftest_random_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
