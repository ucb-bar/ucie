// Coverage of the rules on register values that were evaluated
class register_rule_coverage extends uvm_component;
  uvm_analysis_imp_value_rule #(register_value_rule_e, register_rule_coverage)
      value_imp;
  uvm_analysis_imp_status_rule #(link_status_rule_e, register_rule_coverage)
      status_imp;
  uvm_analysis_imp_log_rule #(capability_log_rule_e, register_rule_coverage)
      log_imp;
  uvm_analysis_imp_error_rule #(error_signal_rule_e, register_rule_coverage)
      error_imp;
  uvm_analysis_imp_test_rule #(link_test_rule_e, register_rule_coverage)
      test_imp;
  uvm_analysis_imp_vendor_rule #(vendor_rule_e, register_rule_coverage)
      vendor_imp;
  uvm_analysis_imp_interrupt_rule #(interrupt_rule_e, register_rule_coverage)
      interrupt_imp;
  uvm_analysis_imp_condition_rule #(link_condition_rule_e,
                                    register_rule_coverage) condition_imp;
  uvm_analysis_imp_phy_rule #(phy_log_rule_e, register_rule_coverage) phy_imp;

  uvm_analysis_imp_overflow_rule #(receiver_overflow_rule_e,
                                   register_rule_coverage) overflow_imp;

  uvm_analysis_imp_start_rule #(training_start_rule_e, register_rule_coverage)
      start_imp;
  uvm_analysis_imp_setting_rule #(phy_setting_rule_e, register_rule_coverage)
      setting_imp;
  uvm_analysis_imp_flag_rule #(trainer_flag_rule_e, register_rule_coverage)
      flag_imp;

  uvm_analysis_imp_answer_rule #(register_answer_rule_e, register_rule_coverage)
      answer_imp;

  `uvm_component_utils(register_rule_coverage)

  covergroup value_rules with function sample(register_value_rule_e rule);
    option.per_instance = 1;
    option.comment = "register attributes and byte enables";
    exercised: coverpoint rule;
  endgroup

  covergroup status_rules with function sample(link_status_rule_e rule);
    option.per_instance = 1;
    option.comment = "ERG-01, ERG-07 and ERG-09, Link Status and errors";
    exercised: coverpoint rule;
  endgroup

  covergroup log_rules with function sample(capability_log_rule_e rule);
    option.per_instance = 1;
    option.comment = "capability logs";
    exercised: coverpoint rule;
  endgroup

  covergroup error_rules with function sample(error_signal_rule_e rule);
    option.per_instance = 1;
    option.comment = "ERG-03 to 05, error pins";
    exercised: coverpoint rule;
  endgroup

  covergroup test_rules with function sample(link_test_rule_e rule);
    option.per_instance = 1;
    option.comment = "RLT-REG-01 and 02, runtime link test";
    exercised: coverpoint rule;
  endgroup

  covergroup vendor_rules with function sample(vendor_rule_e rule);
    option.per_instance = 1;
    option.comment = "vendor registers";
    exercised: coverpoint rule;
  endgroup

  covergroup interrupt_rules with function sample(interrupt_rule_e rule);
    option.per_instance = 1;
    option.comment = "IRQ-REG-01, interrupts";
    exercised: coverpoint rule;
  endgroup

  covergroup condition_rules with function sample(link_condition_rule_e rule);
    option.per_instance = 1;
    option.comment = "width, speed, training and unused features";
    exercised: coverpoint rule;
  endgroup

  covergroup phy_rules with function sample(phy_log_rule_e rule);
    option.per_instance = 1;
    option.comment = "PHY status and error logs";
    exercised: coverpoint rule;
  endgroup

  covergroup overflow_rules with function sample(receiver_overflow_rule_e rule);
    option.per_instance = 1;
    option.comment = "ERG-01, lost sideband packets";
    exercised: coverpoint rule;
  endgroup

  covergroup setting_rules with function sample(phy_setting_rule_e rule);
    option.per_instance = 1;
    option.comment = "settings that reach the PHY";
    exercised: coverpoint rule;
  endgroup

  covergroup flag_rules with function sample(trainer_flag_rule_e rule);
    option.per_instance = 1;
    option.comment = "flags of the software training";
    exercised: coverpoint rule;
  endgroup

  covergroup answer_rules with function sample(register_answer_rule_e rule);
    option.per_instance = 1;
    option.comment = "no built register refuses an access";
    exercised: coverpoint rule;
  endgroup

  covergroup start_rules with function sample(training_start_rule_e rule);
    option.per_instance = 1;
    option.comment = "Start UCIe Link Training";
    exercised: coverpoint rule;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    value_imp = new("value_imp", this);
    status_imp = new("status_imp", this);
    log_imp = new("log_imp", this);
    error_imp = new("error_imp", this);
    test_imp = new("test_imp", this);
    vendor_imp = new("vendor_imp", this);
    interrupt_imp = new("interrupt_imp", this);
    condition_imp = new("condition_imp", this);
    phy_imp = new("phy_imp", this);
    overflow_imp = new("overflow_imp", this);
    start_imp = new("start_imp", this);
    setting_imp = new("setting_imp", this);
    flag_imp = new("flag_imp", this);
    answer_imp = new("answer_imp", this);
    value_rules = new();
    status_rules = new();
    log_rules = new();
    error_rules = new();
    test_rules = new();
    vendor_rules = new();
    interrupt_rules = new();
    condition_rules = new();
    phy_rules = new();
    overflow_rules = new();
    start_rules = new();
    setting_rules = new();
    flag_rules = new();
    answer_rules = new();
  endfunction

  virtual function void write_value_rule(register_value_rule_e rule);
    value_rules.sample(rule);
  endfunction

  virtual function void write_log_rule(capability_log_rule_e rule);
    log_rules.sample(rule);
  endfunction

  virtual function void write_error_rule(error_signal_rule_e rule);
    error_rules.sample(rule);
  endfunction

  virtual function void write_test_rule(link_test_rule_e rule);
    test_rules.sample(rule);
  endfunction

  virtual function void write_vendor_rule(vendor_rule_e rule);
    vendor_rules.sample(rule);
  endfunction

  virtual function void write_interrupt_rule(interrupt_rule_e rule);
    interrupt_rules.sample(rule);
  endfunction

  virtual function void write_condition_rule(link_condition_rule_e rule);
    condition_rules.sample(rule);
  endfunction

  virtual function void write_phy_rule(phy_log_rule_e rule);
    phy_rules.sample(rule);
  endfunction

  virtual function void write_overflow_rule(receiver_overflow_rule_e rule);
    overflow_rules.sample(rule);
  endfunction

  virtual function void write_setting_rule(phy_setting_rule_e rule);
    setting_rules.sample(rule);
  endfunction

  virtual function void write_flag_rule(trainer_flag_rule_e rule);
    flag_rules.sample(rule);
  endfunction

  virtual function void write_answer_rule(register_answer_rule_e rule);
    answer_rules.sample(rule);
  endfunction

  virtual function void write_start_rule(training_start_rule_e rule);
    start_rules.sample(rule);
  endfunction

  virtual function void write_status_rule(link_status_rule_e rule);
    status_rules.sample(rule);
  endfunction
endclass
