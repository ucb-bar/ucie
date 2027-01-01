// Software aborts the training in each of its states, and checks that both dies
// end in TRAINERROR and train again
class ucie_give_up_test extends ucie_link_test;
  `uvm_component_utils(ucie_give_up_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_give_up_vseq::get_type());
  endfunction
endclass
