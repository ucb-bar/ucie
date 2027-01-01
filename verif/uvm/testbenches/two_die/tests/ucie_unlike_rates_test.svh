// Sets a higher maximum rate on one die than on the other, and checks that the
// link comes up at the lower rate
class ucie_unlike_rates_test extends ucie_link_test;
  `uvm_component_utils(ucie_unlike_rates_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_unlike_rates_vseq::get_type());
  endfunction
endclass
