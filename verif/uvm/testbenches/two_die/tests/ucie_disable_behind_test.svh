// Software requests Disabled while a request for Active is pending, and the new
// request may only be sent after the old one has ended
class ucie_disable_behind_test extends ucie_link_test;
  `uvm_component_utils(ucie_disable_behind_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_disable_behind_vseq::get_type());
  endfunction
endclass
