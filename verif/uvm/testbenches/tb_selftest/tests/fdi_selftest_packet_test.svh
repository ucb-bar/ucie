// Upper Layer accesses registers over the configuration bus while the state
// changes. Checks the packets and their responses
class fdi_selftest_packet_test extends
    layer_selftest_packet_test #(fdi_agent, fdi_config);
  `uvm_component_utils(fdi_selftest_packet_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
