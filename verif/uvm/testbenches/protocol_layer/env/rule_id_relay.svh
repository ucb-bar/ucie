// Forwards the evaluated rules of the checkers with one rule type, under their
// message IDs
class rule_id_relay #(type rule_t = int) extends uvm_subscriber #(rule_t);
  `uvm_component_param_utils(rule_id_relay #(rule_t))

  rule_id_coverage coverage;
  local protocol_rule_checker #(rule_t) judge;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Several checkers may share their rules and the prefix of their message IDs
  function void follow(protocol_rule_checker #(rule_t) judge);
    this.judge = judge;
    judge.rule_port.connect(analysis_export);
  endfunction

  virtual function void write(rule_t t);
    coverage.note(judge.rule_id(t));
  endfunction
endclass
