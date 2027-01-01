// Agent for the registers and the software behind them
class adapter_register_agent extends uvm_agent;
  uvm_sequencer #(adapter_register_item) sequencer;
  adapter_register_driver driver;
  adapter_register_monitor monitor;
  uvm_analysis_port #(adapter_register_event) event_port;

  `uvm_component_utils(adapter_register_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_port = new("event_port", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    virtual adapter_register_if adapter_register_vif;
    super.build_phase(phase);
    if (!uvm_config_db #(virtual adapter_register_if)::get(
            this, "", "vif", adapter_register_vif))
      `uvm_fatal("no_interface", "no adapter_register_if named vif")
    monitor = adapter_register_monitor::type_id::create("monitor", this);
    monitor.adapter_register_vif = adapter_register_vif;
    if (get_is_active() == UVM_PASSIVE) return;
    sequencer = uvm_sequencer #(adapter_register_item)::type_id::create(
        "sequencer", this);
    driver = adapter_register_driver::type_id::create("driver", this);
    driver.adapter_register_vif = adapter_register_vif;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    monitor.event_port.connect(event_port);
    if (driver != null)
      driver.seq_item_port.connect(sequencer.seq_item_export);
  endfunction
endclass
