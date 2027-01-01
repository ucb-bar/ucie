// Covers which shared rules were evaluated
class layer_rule_coverage extends uvm_subscriber #(layer_rule_e);
  `uvm_component_utils(layer_rule_coverage)

  covergroup rules with function sample(layer_rule_e rule);
    option.per_instance = 1;
    option.comment = "every rule the monitor checks";
    exercised: coverpoint rule {
      // L1 and L2 are never entered, as every PM request is refused
      ignore_bins no_power_management = {LayerPmRequested};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rules = new();
  endfunction

  virtual function void write(layer_rule_e t);
    rules.sample(t);
  endfunction
endclass
