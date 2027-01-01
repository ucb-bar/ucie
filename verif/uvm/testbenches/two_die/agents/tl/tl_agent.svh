// One TileLink port. The role selects its driver, and a passive agent only
// monitors.
class tl_agent extends uvm_agent;
  tl_agent_cfg     cfg;
  tl_sequencer     sequencer;
  tl_monitor       monitor;
  tl_host_driver   host_driver;
  tl_device_driver device_driver;

  `uvm_component_utils(tl_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(tl_agent_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("no_cfg", "no tl_agent_cfg for this agent")
    monitor = tl_monitor::type_id::create("monitor", this);
    monitor.tl_vif = cfg.tl_vif;
    if (cfg.is_active == UVM_PASSIVE) return;
    sequencer = tl_sequencer::type_id::create("sequencer", this);
    if (cfg.role == TlRoleHost) begin
      host_driver = tl_host_driver::type_id::create("host_driver", this);
      host_driver.cfg = cfg;
    end else begin
      device_driver =
        tl_device_driver::type_id::create("device_driver", this);
      device_driver.cfg = cfg;
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    if (cfg.is_active == UVM_PASSIVE) return;
    if (cfg.role == TlRoleHost)
      host_driver.seq_item_port.connect(sequencer.seq_item_export);
    else begin
      device_driver.seq_item_port.connect(sequencer.seq_item_export);
      monitor.request_ap.connect(sequencer.request_fifo.analysis_export);
    end
  endfunction
endclass
