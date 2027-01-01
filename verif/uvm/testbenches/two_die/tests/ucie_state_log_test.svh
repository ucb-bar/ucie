// Checks the training states that software can read once the link is up
class ucie_state_log_test extends ucie_base_test;
  `uvm_component_utils(ucie_state_log_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void choose_trainer();
    ucie_trainer_seq::type_id::set_type_override(
      ucie_state_log_trainer_seq::get_type());
  endfunction

  task main_phase(uvm_phase phase);
    ucie_state_log_vseq vseq = ucie_state_log_vseq::type_id::create("vseq");
    phase.raise_objection(this, "the virtual sequence runs");
    vseq.start(env.vsequencer);
    phase.drop_objection(this, "the virtual sequence runs");
  endtask
endclass
