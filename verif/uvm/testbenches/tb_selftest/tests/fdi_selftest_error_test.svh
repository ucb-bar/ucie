// Injects the fault selected by +error on one side, and checks that the monitor
// reports it
class fdi_selftest_error_test extends
    layer_selftest_error_test #(fdi_agent, fdi_config);
  `uvm_component_utils(fdi_selftest_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
