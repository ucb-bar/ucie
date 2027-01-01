// Cuts a Valid wire so that training fails, and checks the training states that
// software can read afterwards
class ucie_error_log_test extends ucie_state_log_test;
  `uvm_component_utils(ucie_error_log_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    cfg.cut_valid = 1;
    ucie_state_log_seq::type_id::set_type_override(
      ucie_error_log_seq::get_type());
  endfunction
endclass
