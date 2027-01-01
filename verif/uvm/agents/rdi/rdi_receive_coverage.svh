// Covers which rules on the PHY's receive data were evaluated
class rdi_receive_coverage extends uvm_subscriber #(rdi_receive_rule_e);
  `uvm_component_utils(rdi_receive_coverage)

  covergroup rules with function sample(rdi_receive_rule_e rule);
    option.per_instance = 1;
    option.comment = "pl_valid, pl_error and pl_inband_pres of RDI";
    exercised: coverpoint rule;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rules = new();
  endfunction

  virtual function void write(rdi_receive_rule_e t);
    rules.sample(t);
  endfunction
endclass
