typedef enum int {NoRule} no_rule_e;

// Counts the evaluations of each rule, so a rule that never triggered is
// reported as a coverage gap instead of a pass
virtual class protocol_rule_checker #(type rule_t = no_rule_e) extends
    uvm_component implements rule_judge;
  uvm_analysis_port #(rule_t) rule_port;

  // Interface in front of the message ID, for a checker that serves several
  // interfaces. It is empty if the enum already names the block
  string interface_prefix;

  protected int unsigned evaluations[rule_t];
  protected int unsigned violations[rule_t];

  // Evaluations before the last reset or lost link
  local int unsigned evaluated_before[rule_t];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rule_port = new("rule_port", this);
  endfunction

  pure virtual function string rule_name(rule_t rule);

  // Message ID of a rule, which testbench.yaml and plusargs use as well
  function string rule_id(rule_t rule);
    if (interface_prefix == "") return snake_case(rule_name(rule));
    return {interface_prefix, "_", snake_case(rule_name(rule))};
  endfunction

  protected function bit evaluate(rule_t rule, bit holds);
    evaluations[rule]++;
    return holds;
  endfunction

  protected function void report_violation(rule_t rule, string message);
    violations[rule]++;
    `uvm_error(rule_id(rule), message)
  endfunction

  function int unsigned get_evaluations(rule_t rule);
    return evaluations.exists(rule) ? evaluations[rule] : 0;
  endfunction

  virtual function void note_disturbance();
    evaluated_before = evaluations;
  endfunction

  function int unsigned judged_since(rule_t rule);
    int unsigned earlier =
        evaluated_before.exists(rule) ? evaluated_before[rule] : 0;
    return get_evaluations(rule) - earlier;
  endfunction

  virtual function int unsigned judged_since_disturbance();
    judged_since_disturbance = 0;
    foreach (evaluations[rule])
      judged_since_disturbance += judged_since(rule);
  endfunction

  virtual function int unsigned judged_in_all();
    judged_in_all = 0;
    foreach (evaluations[rule]) judged_in_all += evaluations[rule];
  endfunction

  virtual function bit is_switched_off();
    return 0;
  endfunction

  function int unsigned get_total_violations();
    return violations.sum() with (int'(item));
  endfunction

  // Some rules are only evaluated in the check phase. A rule without an
  // evaluation is reported with a count of 0.
  virtual function void report_phase(uvm_phase phase);
    rule_t rule = rule.first();
    super.report_phase(phase);
    repeat (rule.num()) begin
      if (evaluations.exists(rule)) rule_port.write(rule);
      `uvm_info("rule_count", $sformatf("%s evaluated %0d violated %0d",
                rule_id(rule), get_evaluations(rule),
                violations.exists(rule) ? violations[rule] : 0), UVM_LOW)
      rule = rule.next();
    end
  endfunction
endclass
