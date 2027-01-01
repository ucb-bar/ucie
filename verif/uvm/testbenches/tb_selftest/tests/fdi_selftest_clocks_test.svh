// Sends random traffic with a separate clock for each data direction, from
// slightly faster than the main clock to the slowest of a PHY. Checks that all
// words and packets arrive unchanged
class fdi_selftest_clocks_test extends
    layer_selftest_clocks_test #(fdi_agent, fdi_config);
  `uvm_component_utils(fdi_selftest_clocks_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
