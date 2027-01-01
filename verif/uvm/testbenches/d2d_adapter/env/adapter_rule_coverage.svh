// Coverage of the Adapter rules that were evaluated
class adapter_rule_coverage extends uvm_component;
  uvm_analysis_imp_exchange #(parameter_exchange_rule_e, adapter_rule_coverage)
      exchange_imp;
  uvm_analysis_imp_message #(adapter_message_rule_e, adapter_rule_coverage)
      message_imp;
  uvm_analysis_imp_hierarchy #(link_hierarchy_rule_e, adapter_rule_coverage)
      hierarchy_imp;
  uvm_analysis_imp_speed #(link_speed_rule_e, adapter_rule_coverage) speed_imp;
  uvm_analysis_imp_training #(training_pin_rule_e, adapter_rule_coverage)
      training_imp;
  uvm_analysis_imp_data #(adapter_data_rule_e, adapter_rule_coverage) data_imp;
  uvm_analysis_imp_access #(register_access_rule_e, adapter_rule_coverage)
      access_imp;
  uvm_analysis_imp_mailbox #(mailbox_rule_e, adapter_rule_coverage) mailbox_imp;
  uvm_analysis_imp_spoiled #(spoiled_packet_rule_e, adapter_rule_coverage)
      spoiled_imp;
  uvm_analysis_imp_priority #(exit_priority_rule_e, adapter_rule_coverage)
      priority_imp;
  uvm_analysis_imp_next_link #(next_link_rule_e, adapter_rule_coverage)
      next_link_imp;
  uvm_analysis_imp_exit_answer #(exit_answer_rule_e, adapter_rule_coverage)
      exit_answer_imp;
  uvm_analysis_imp_link_start #(link_start_rule_e, adapter_rule_coverage)
      link_start_imp;
  uvm_analysis_imp_rdi_stall #(rdi_stall_rule_e, adapter_rule_coverage)
      rdi_stall_imp;

  `uvm_component_utils(adapter_rule_coverage)

  covergroup exchange_rules with function sample(
      parameter_exchange_rule_e rule);
    option.per_instance = 1;
    option.comment = "parameter exchange, its errors and their log";
    exercised: coverpoint rule;
  endgroup

  covergroup message_rules with function sample(adapter_message_rule_e rule);
    option.per_instance = 1;
    option.comment = "bring-up, PM flow and timeouts";
    exercised: coverpoint rule;
  endgroup

  covergroup hierarchy_rules with function sample(link_hierarchy_rule_e rule);
    option.per_instance = 1;
    option.comment = "state machine hierarchy, Retrain and the way down";
    exercised: coverpoint rule;
  endgroup

  covergroup speed_rules with function sample(link_speed_rule_e rule);
    option.per_instance = 1;
    option.comment = "pl_speedmode, pl_max_speedmode and pl_lnk_cfg";
    exercised: coverpoint rule;
  endgroup

  covergroup training_rules with function sample(training_pin_rule_e rule);
    option.per_instance = 1;
    option.comment = "pl_phyinrecenter of FDI";
    exercised: coverpoint rule;
  endgroup

  covergroup data_rules with function sample(adapter_data_rule_e rule);
    option.per_instance = 1;
    option.comment = "Raw Format data and the receiver handshake";
    exercised: coverpoint rule;
  endgroup

  covergroup access_rules with function sample(register_access_rule_e rule);
    option.per_instance = 1;
    option.comment = "register access packets";
    exercised: coverpoint rule;
  endgroup

  covergroup mailbox_rules with function sample(mailbox_rule_e rule);
    option.per_instance = 1;
    option.comment = "MBX-01 to 05, ERG-08 and ERG-10, the mailbox";
    exercised: coverpoint rule;
  endgroup

  covergroup spoiled_rules with function sample(spoiled_packet_rule_e rule);
    option.per_instance = 1;
    option.comment = "parity errors and destinations of messages";
    exercised: coverpoint rule;
  endgroup

  covergroup priority_rules with function sample(exit_priority_rule_e rule);
    option.per_instance = 1;
    option.comment = "priority of LinkError, Disabled and LinkReset";
    exercised: coverpoint rule;
  endgroup

  covergroup next_link_rules with function sample(next_link_rule_e rule);
    option.per_instance = 1;
    option.comment = "a link after an old request to leave";
    exercised: coverpoint rule;
  endgroup

  covergroup exit_answer_rules with function sample(exit_answer_rule_e rule);
    option.per_instance = 1;
    option.comment = "the time of our answers to LinkReset and Disabled";
    exercised: coverpoint rule;
  endgroup

  covergroup link_start_rules with function sample(link_start_rule_e rule);
    option.per_instance = 1;
    option.comment = "the way of RDI out of Reset";
    exercised: coverpoint rule;
  endgroup

  covergroup rdi_stall_rules with function sample(rdi_stall_rule_e rule);
    option.per_instance = 1;
    option.comment = "the Adapter's half of the stall handshake on RDI";
    exercised: coverpoint rule;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    exchange_imp = new("exchange_imp", this);
    message_imp = new("message_imp", this);
    hierarchy_imp = new("hierarchy_imp", this);
    speed_imp = new("speed_imp", this);
    training_imp = new("training_imp", this);
    data_imp = new("data_imp", this);
    access_imp = new("access_imp", this);
    mailbox_imp = new("mailbox_imp", this);
    spoiled_imp = new("spoiled_imp", this);
    priority_imp = new("priority_imp", this);
    next_link_imp = new("next_link_imp", this);
    exit_answer_imp = new("exit_answer_imp", this);
    link_start_imp = new("link_start_imp", this);
    rdi_stall_imp = new("rdi_stall_imp", this);
    exchange_rules = new();
    message_rules = new();
    hierarchy_rules = new();
    speed_rules = new();
    training_rules = new();
    data_rules = new();
    access_rules = new();
    mailbox_rules = new();
    spoiled_rules = new();
    priority_rules = new();
    next_link_rules = new();
    exit_answer_rules = new();
    link_start_rules = new();
    rdi_stall_rules = new();
  endfunction

  virtual function void write_exchange(parameter_exchange_rule_e rule);
    exchange_rules.sample(rule);
  endfunction

  virtual function void write_message(adapter_message_rule_e rule);
    message_rules.sample(rule);
  endfunction

  virtual function void write_hierarchy(link_hierarchy_rule_e rule);
    hierarchy_rules.sample(rule);
  endfunction

  virtual function void write_speed(link_speed_rule_e rule);
    speed_rules.sample(rule);
  endfunction

  virtual function void write_training(training_pin_rule_e rule);
    training_rules.sample(rule);
  endfunction

  virtual function void write_data(adapter_data_rule_e rule);
    data_rules.sample(rule);
  endfunction

  virtual function void write_mailbox(mailbox_rule_e rule);
    mailbox_rules.sample(rule);
  endfunction

  virtual function void write_spoiled(spoiled_packet_rule_e rule);
    spoiled_rules.sample(rule);
  endfunction

  virtual function void write_priority(exit_priority_rule_e rule);
    priority_rules.sample(rule);
  endfunction

  virtual function void write_next_link(next_link_rule_e rule);
    next_link_rules.sample(rule);
  endfunction

  virtual function void write_exit_answer(exit_answer_rule_e rule);
    exit_answer_rules.sample(rule);
  endfunction

  virtual function void write_link_start(link_start_rule_e rule);
    link_start_rules.sample(rule);
  endfunction

  virtual function void write_rdi_stall(rdi_stall_rule_e rule);
    rdi_stall_rules.sample(rule);
  endfunction

  virtual function void write_access(register_access_rule_e rule);
    access_rules.sample(rule);
  endfunction
endclass
