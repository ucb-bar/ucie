// Repeats the reset during traffic, for less than one period of the data clock
// or longer. Checks that traffic works again after the last reset
class fdi_selftest_reset_test extends
    layer_selftest_reset_test #(fdi_agent, fdi_config);
  `uvm_component_utils(fdi_selftest_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
