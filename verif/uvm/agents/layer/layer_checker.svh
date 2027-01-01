// Base class for checkers of rules that RDI and FDI share
virtual class layer_checker extends layer_pin_checker #(layer_rule_e);
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(layer_rule_e rule);
    return rule.name();
  endfunction
endclass
