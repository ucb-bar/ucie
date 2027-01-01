// Monitors the FDI state pins of one die and can drive requests in place of its
// Protocol Layer
class fdi_agent extends uvm_agent;
  virtual fdi_if            fdi_vif;
  uvm_sequencer #(fdi_item) sequencer;
  fdi_driver                driver;
  fdi_monitor               monitor;

  `uvm_component_utils(fdi_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual fdi_if)::get(this, "", "vif", fdi_vif))
      `uvm_fatal("no_vif", "no state pins for this agent")
    sequencer       = uvm_sequencer#(fdi_item)::type_id::create("sequencer", this);
    driver          = fdi_driver::type_id::create("driver", this);
    monitor         = fdi_monitor::type_id::create("monitor", this);
    driver.fdi_vif  = fdi_vif;
    monitor.fdi_vif = fdi_vif;
  endfunction

  function void connect_phase(uvm_phase phase);
    driver.seq_item_port.connect(sequencer.seq_item_export);
  endfunction
endclass
