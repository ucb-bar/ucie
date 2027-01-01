// Passive monitors of one direction, for the mainband and the sideband
class link_agent extends uvm_agent;
  link_agent_cfg cfg;
  link_monitor   monitor;
  sb_monitor     sideband;

  `uvm_component_utils(link_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(link_agent_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("no_cfg", "no link_agent_cfg for this agent")
    monitor      = link_monitor::type_id::create("monitor", this);
    monitor.cfg  = cfg;
    sideband     = sb_monitor::type_id::create("sideband", this);
    sideband.cfg = cfg;
  endfunction

  function void connect_phase(uvm_phase phase);
    sideband.ap.connect(monitor.packet_export);
  endfunction
endclass
