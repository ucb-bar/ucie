// Drives the Protocol Layer or the Adapter side of FDI, or checks both sides as
// a passive agent
class fdi_agent extends layer_agent #(virtual fdi_if);
  fdi_monitor m_fdi_monitor;
  fdi_link_coverage link_coverage;
  fdi_rule_coverage own_rule_coverage;

  `uvm_component_utils(fdi_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function layer_monitor #(virtual fdi_if) create_monitor(
      string name);
    m_fdi_monitor = fdi_monitor::type_id::create(name, this);
    return m_fdi_monitor;
  endfunction

  protected virtual function layer_driver #(virtual fdi_if)
      create_upper_driver(string name);
    return fdi_protocol_driver::type_id::create(name, this);
  endfunction

  protected virtual function layer_driver #(virtual fdi_if)
      create_lower_driver(string name);
    return fdi_adapter_driver::type_id::create(name, this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!cfg.has_coverage) return;
    link_coverage = fdi_link_coverage::type_id::create("link_coverage", this);
    if (cfg.has_checks)
      own_rule_coverage =
          fdi_rule_coverage::type_id::create("own_rule_coverage", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (link_coverage != null) begin
      m_fdi_monitor.event_port.connect(link_coverage.event_imp);
      m_fdi_monitor.flit_port.connect(link_coverage.flit_imp);
    end
    if (own_rule_coverage == null) return;
    m_fdi_monitor.receiver_checker.rule_port.connect(
        own_rule_coverage.receiver_imp);
    m_fdi_monitor.bring_up_checker.rule_port.connect(
        own_rule_coverage.bring_up_imp);
    m_fdi_monitor.format_checker.rule_port.connect(own_rule_coverage.format_imp);
  endfunction
endclass
