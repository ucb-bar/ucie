// Local Adapter above RDI, as far as it is visible to the remote's Adapter.
// Data is sent in either direction only after both have completed their own
// Active handshake
class own_adapter extends uvm_component;
  layer_packet_agent bus;
  sideband_adapter_partner partner;
  sideband_config cfg;

  uvm_analysis_imp #(layer_event, own_adapter) event_imp;

  local sideband_remote_sequence speaker;

  `uvm_component_utils(own_adapter)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_config_db #(sideband_config)::set(this, "bus", "cfg", cfg);
    bus = layer_packet_agent::type_id::create("bus", this);
    partner = sideband_adapter_partner::type_id::create("partner");
    speaker = sideband_remote_sequence::type_id::create("speaker");
    speaker.adapter = partner;
    speaker.answers_rdi = 0;
    speaker.answers_training = 0;
  endfunction

  virtual task run_phase(uvm_phase phase);
    speaker.start(bus.sequencer);
  endtask

  virtual function void write(layer_event item);
    bit was_active = is_active(item.past.pl_state_sts);
    if (item.kind == LayerEventResetStarted) lose_link();
    if (item.kind != LayerEventStatusChanged) return;
    if (is_link_down(item.now.pl_state_sts)) lose_link();
    else if (is_active(item.now.pl_state_sts)) begin
      if (!was_active) partner.enter_rdi_active();
    end else if (was_active) partner.leave_rdi_active();
  endfunction

  local function void lose_link();
    partner.restart();
    bus.sequencer.release_all();
  endfunction
endclass
