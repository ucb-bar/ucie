// Covers which FDI rules were evaluated
class fdi_rule_coverage extends uvm_component;
  uvm_analysis_imp_receiver #(fdi_receiver_rule_e, fdi_rule_coverage)
      receiver_imp;
  uvm_analysis_imp_bring_up #(fdi_bring_up_rule_e, fdi_rule_coverage)
      bring_up_imp;
  uvm_analysis_imp_format #(fdi_format_rule_e, fdi_rule_coverage) format_imp;

  `uvm_component_utils(fdi_rule_coverage)

  covergroup receiver_rules with function sample(fdi_receiver_rule_e rule);
    option.per_instance = 1;
    option.comment = "FDI-RXACT, receiver handshake and pl_error";
    exercised: coverpoint rule;
  endgroup

  covergroup bring_up_rules with function sample(fdi_bring_up_rule_e rule);
    option.per_instance = 1;
    option.comment = "bring-up, pl_inband_pres and pl_protocol";
    exercised: coverpoint rule;
  endgroup

  covergroup format_rules with function sample(fdi_format_rule_e rule);
    option.per_instance = 1;
    option.comment = "streams and pins without use in Raw Format";
    exercised: coverpoint rule;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    receiver_imp = new("receiver_imp", this);
    bring_up_imp = new("bring_up_imp", this);
    format_imp = new("format_imp", this);
    receiver_rules = new();
    bring_up_rules = new();
    format_rules = new();
  endfunction

  virtual function void write_receiver(fdi_receiver_rule_e rule);
    receiver_rules.sample(rule);
  endfunction

  virtual function void write_bring_up(fdi_bring_up_rule_e rule);
    bring_up_rules.sample(rule);
  endfunction

  virtual function void write_format(fdi_format_rule_e rule);
    format_rules.sample(rule);
  endfunction
endclass
