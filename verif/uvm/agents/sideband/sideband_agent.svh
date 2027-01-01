// Models the remote as an active agent, or checks both directions as a passive
// one
class sideband_agent extends uvm_agent;
  sideband_config cfg;
  sideband_sequencer sequencer;
  sideband_driver driver;
  sideband_monitor monitor;
  sideband_packet_coverage packet_coverage;
  sideband_link_coverage link_coverage;
  sideband_rule_coverage rule_coverage;

  uvm_analysis_port #(sideband_packet) packet_port;

  `uvm_component_utils(sideband_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_port = new("packet_port", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(sideband_config)::get(this, "", "cfg", cfg))
      `uvm_fatal("no_config", "no sideband_config named cfg")
    is_active = cfg.is_active;
    monitor = sideband_monitor::type_id::create("monitor", this);
    monitor.cfg = cfg;
    if (is_active == UVM_ACTIVE) build_driver();
    if (cfg.has_coverage) begin
      packet_coverage =
          sideband_packet_coverage::type_id::create("packet_coverage", this);
      link_coverage =
          sideband_link_coverage::type_id::create("link_coverage", this);
      link_coverage.cfg = cfg;
    end
    if (cfg.has_coverage && cfg.has_checks)
      rule_coverage =
          sideband_rule_coverage::type_id::create("rule_coverage", this);
  endfunction

  local function void build_driver();
    sequencer = sideband_sequencer::type_id::create("sequencer", this);
    sequencer.cfg = cfg;
    if (cfg.transport == SidebandTransportSerial)
      driver = sideband_serial_driver::type_id::create("driver", this);
    else
      driver = sideband_parallel_driver::type_id::create("driver", this);
    driver.cfg = cfg;
  endfunction

  // On a bus with whole packets no pin shows that the sideband is down, so the
  // environment reports it. Packets of both sides are lost until
  // restart_link(), and all open exchanges end.
  function void stop_link();
    set_link_down(1);
  endfunction

  function void restart_link();
    set_link_down(0);
  endfunction

  local function void set_link_down(bit is_down);
    if (cfg.has_checks) monitor.link_checker.set_link_down(is_down);
    if (is_active != UVM_ACTIVE) return;
    sequencer.release_all();
    driver.is_link_down = is_down;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    monitor.packet_port.connect(packet_port);
    if (is_active == UVM_ACTIVE) begin
      driver.seq_item_port.connect(sequencer.seq_item_export);
      monitor.packet_port.connect(sequencer.packet_imp);
    end
    if (cfg.has_coverage) begin
      monitor.packet_port.connect(packet_coverage.analysis_export);
      monitor.packet_port.connect(link_coverage.analysis_export);
    end
    if (rule_coverage != null) begin
      monitor.packet_checker.rule_port.connect(rule_coverage.packet_imp);
      monitor.link_checker.rule_port.connect(rule_coverage.link_imp);
    end
  endfunction
endclass
