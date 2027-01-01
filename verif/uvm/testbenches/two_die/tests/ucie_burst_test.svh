// Runs training tests with a clock in bursts, as software or the remote can
// request them, and checks the results and the link afterwards
class ucie_burst_test extends ucie_link_test;
  `uvm_component_utils(ucie_burst_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void choose_trainer();
    ucie_trainer_seq::type_id::set_type_override(
      ucie_burst_trainer_seq::get_type());
  endfunction
endclass
