// One side of RDI or FDI, or a passive agent for both sides. The agents for RDI
// and FDI set the interface type.
class layer_agent #(type vif_t = int) extends uvm_agent;
  `uvm_component_param_utils(layer_agent #(vif_t))

  layer_config cfg;
  layer_sequencer sequencer;
  layer_driver #(vif_t) driver;
  layer_monitor #(vif_t) monitor;
  layer_link_status link;

  layer_state_coverage state_coverage;
  layer_handshake_coverage handshake_coverage;
  layer_traffic_coverage traffic_coverage;
  layer_rule_coverage rule_coverage;

  uvm_analysis_port #(layer_event) event_port;
  uvm_analysis_port #(layer_flit) flit_port;
  uvm_analysis_port #(layer_flit) lone_error_port;
  uvm_analysis_port #(sideband_packet) packet_port;
  uvm_analysis_port #(sideband_packet) spoiled_port;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_port = new("event_port", this);
    flit_port = new("flit_port", this);
    lone_error_port = new("lone_error_port", this);
    packet_port = new("packet_port", this);
    spoiled_port = new("spoiled_port", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(layer_config)::get(this, "", "cfg", cfg))
      `uvm_fatal("no_config", "no layer_config named cfg")
    is_active = cfg.is_active;
    link = layer_link_status::type_id::create("link");
    monitor = create_monitor("monitor");
    monitor.cfg = cfg;
    monitor.link = link;
    if (is_active == UVM_ACTIVE) build_driver();
    if (cfg.has_coverage) build_coverage();
  endfunction

  local function void build_driver();
    sequencer = layer_sequencer::type_id::create("sequencer", this);
    sequencer.cfg = cfg;
    sequencer.link = link;
    driver = cfg.role == LayerRoleUpper ? create_upper_driver("driver")
                                     : create_lower_driver("driver");
    driver.cfg = cfg;
    driver.link_status = link;
  endfunction

  protected virtual function layer_monitor #(vif_t) create_monitor(string name);
    return layer_monitor #(vif_t)::type_id::create(name, this);
  endfunction

  protected virtual function layer_driver #(vif_t) create_upper_driver(
      string name);
    return layer_upper_driver #(vif_t)::type_id::create(name, this);
  endfunction

  protected virtual function layer_driver #(vif_t) create_lower_driver(
      string name);
    return layer_lower_driver #(vif_t)::type_id::create(name, this);
  endfunction

  local function void build_coverage();
    state_coverage =
        layer_state_coverage::type_id::create("state_coverage", this);
    handshake_coverage =
        layer_handshake_coverage::type_id::create("handshake_coverage", this);
    traffic_coverage =
        layer_traffic_coverage::type_id::create("traffic_coverage", this);
    if (cfg.has_checks)
      rule_coverage =
          layer_rule_coverage::type_id::create("rule_coverage", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    monitor.event_port.connect(event_port);
    monitor.flit_port.connect(flit_port);
    monitor.lone_error_port.connect(lone_error_port);
    monitor.packet_port.connect(packet_port);
    monitor.spoiled_port.connect(spoiled_port);
    if (is_active == UVM_ACTIVE)
      driver.seq_item_port.connect(sequencer.seq_item_export);
    if (!cfg.has_coverage) return;
    monitor.event_port.connect(state_coverage.analysis_export);
    monitor.event_port.connect(handshake_coverage.analysis_export);
    monitor.flit_port.connect(traffic_coverage.flit_imp);
    monitor.packet_port.connect(traffic_coverage.packet_imp);
    monitor.event_port.connect(traffic_coverage.event_imp);
    if (rule_coverage != null)
      foreach (monitor.checkers[i])
        monitor.checkers[i].rule_port.connect(rule_coverage.analysis_export);
  endfunction
endclass
