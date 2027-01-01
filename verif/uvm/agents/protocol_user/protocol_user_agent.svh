// Models the user of the Protocol Layer and the software that controls the link
class protocol_user_agent extends uvm_agent;
  protocol_user_config cfg;
  uvm_sequencer #(protocol_user_item) sequencer;
  protocol_user_driver driver;
  protocol_user_monitor monitor;
  protocol_user_coverage coverage;
  uvm_analysis_port #(protocol_user_event) event_port;

  `uvm_component_utils(protocol_user_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_port = new("event_port", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(protocol_user_config)::get(this, "", "cfg", cfg))
      `uvm_fatal("no_config", "no protocol_user_config named cfg")
    is_active = cfg.is_active;
    monitor = protocol_user_monitor::type_id::create("monitor", this);
    if (cfg.has_coverage)
      coverage = protocol_user_coverage::type_id::create("coverage", this);
    if (is_active == UVM_PASSIVE) return;
    sequencer = uvm_sequencer #(protocol_user_item)::type_id::create(
        "sequencer", this);
    driver = protocol_user_driver::type_id::create("driver", this);
    driver.cfg = cfg;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    monitor.event_port.connect(event_port);
    if (coverage != null) monitor.event_port.connect(coverage.analysis_export);
    if (driver != null)
      driver.seq_item_port.connect(sequencer.seq_item_export);
  endfunction
endclass
