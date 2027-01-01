// The Adapter requests Active during a training that its remote started, and a
// failure has to take RDI to LinkError
class ucie_late_request_test extends ucie_link_test;
  `uvm_component_utils(ucie_late_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_late_request_vseq::get_type());
  endfunction
endclass
