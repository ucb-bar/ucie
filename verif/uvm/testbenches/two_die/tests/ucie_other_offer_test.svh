// Remote advertises different capabilities, and a link may only come up if
// both dies have a protocol and a format in common
class ucie_other_offer_test extends ucie_link_test;
  `uvm_component_utils(ucie_other_offer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_other_offer_vseq::get_type());
  endfunction
endclass
