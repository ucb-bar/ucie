// Runs sideband sequences over the configuration bus of a layer agent. On the
// Lower Layer they model the remote, and on the Upper Layer the design itself.
class layer_packet_agent extends uvm_component;
  sideband_config cfg;
  layer_sequencer bus_sequencer;
  sideband_sequencer sequencer;
  layer_remote_driver driver;

  // Connected to the ports of the layer agent. The events are for a side whose
  // register accesses only end with a reset and not with the link.
  uvm_analysis_imp #(sideband_packet, layer_packet_agent) packet_imp;
  uvm_analysis_imp_layer_event #(layer_event, layer_packet_agent) event_imp;

  // Set if this checker has to restart together with the agent
  sideband_link_checker link_checker;

  `uvm_component_utils(layer_packet_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(sideband_config)::get(this, "", "cfg", cfg))
      `uvm_fatal("no_config", "no sideband_config named cfg")
    sequencer = sideband_sequencer::type_id::create("sequencer", this);
    sequencer.cfg = cfg;
    driver = layer_remote_driver::type_id::create("driver", this);
    driver.cfg = cfg;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    driver.seq_item_port.connect(sequencer.seq_item_export);
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    if (bus_sequencer == null) `uvm_fatal("no_bus", "no sequencer to send with")
    driver.bus_sequencer = bus_sequencer;
  endfunction

  // For the sequences, received packets always have
  // SidebandDirectionFromRemote, regardless of the side that the sequences
  // model
  virtual function void write(sideband_packet packet);
    sideband_packet seen;
    if (!$cast(seen, packet.clone())) `uvm_fatal("clone", "not a packet")
    if (bus_sequencer.cfg.role == LayerRoleUpper)
      seen.direction = packet.direction == SidebandDirectionToRemote ?
                       SidebandDirectionFromRemote : SidebandDirectionToRemote;
    sequencer.write(seen);
  endfunction

  virtual function void write_layer_event(layer_event item);
    if (item.kind != LayerEventResetStarted) return;
    sequencer.release_all();
    if (link_checker != null) link_checker.forget_history();
  endfunction
endclass
