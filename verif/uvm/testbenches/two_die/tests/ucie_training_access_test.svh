// Remote reads registers of each die during the training, and checks that
// the answers arrive before the link is active. The testbench puts these reads
// on the wire, since the design's Adapter sends none at that time.
class ucie_training_access_test extends ucie_mailbox_test;
  `uvm_component_utils(ucie_training_access_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_training_access_vseq::get_type());
  endfunction
endclass
