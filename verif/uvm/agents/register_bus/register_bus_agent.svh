class register_bus_agent extends uvm_agent;
  uvm_sequencer #(register_bus_item) sequencer;
  register_bus_driver driver;
  register_bus_monitor monitor;
  uvm_analysis_port #(register_bus_item) request_port;
  uvm_analysis_port #(register_bus_item) access_port;

  `uvm_component_utils(register_bus_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    request_port = new("request_port", this);
    access_port = new("access_port", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    virtual register_bus_if register_bus_vif;
    super.build_phase(phase);
    if (!uvm_config_db #(virtual register_bus_if)::get(this, "", "vif", register_bus_vif))
      `uvm_fatal("no_interface", "no register_bus_if named vif")
    monitor = register_bus_monitor::type_id::create("monitor", this);
    monitor.register_bus_vif = register_bus_vif;
    if (get_is_active() == UVM_PASSIVE) return;
    sequencer = uvm_sequencer #(register_bus_item)::type_id::create(
        "sequencer", this);
    driver = register_bus_driver::type_id::create("driver", this);
    driver.register_bus_vif = register_bus_vif;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    monitor.request_port.connect(request_port);
    monitor.access_port.connect(access_port);
    if (driver != null)
      driver.seq_item_port.connect(sequencer.seq_item_export);
  endfunction
endclass
