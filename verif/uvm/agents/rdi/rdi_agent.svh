// Drives the Adapter or the PHY side of RDI, or checks both sides as a passive
// agent
class rdi_agent extends layer_agent #(virtual rdi_if);
  rdi_monitor m_rdi_monitor;
  rdi_receive_coverage receive_coverage;

  `uvm_component_utils(rdi_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function layer_monitor #(virtual rdi_if) create_monitor(
      string name);
    m_rdi_monitor = rdi_monitor::type_id::create(name, this);
    return m_rdi_monitor;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (cfg.has_coverage && cfg.has_checks)
      receive_coverage =
          rdi_receive_coverage::type_id::create("receive_coverage", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (receive_coverage != null)
      m_rdi_monitor.receive_checker.rule_port.connect(
          receive_coverage.analysis_export);
  endfunction
endclass
