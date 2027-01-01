// Remote's Adapter sends error messages, and each has to set its own status
// bit and end the link only if it is fatal and not masked
class ucie_error_message_test extends ucie_link_test;
  `uvm_component_utils(ucie_error_message_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_error_message_vseq::get_type());
  endfunction
endclass
