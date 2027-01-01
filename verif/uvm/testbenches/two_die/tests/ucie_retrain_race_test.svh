// Software sends new requests while a retrain returns the link to ACTIVE, and
// checks that each one is served
class ucie_retrain_race_test extends ucie_link_test;
  `uvm_component_utils(ucie_retrain_race_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_retrain_race_vseq::get_type());
  endfunction
endclass
