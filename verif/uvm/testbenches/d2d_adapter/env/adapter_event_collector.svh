// Passes on the events of all monitors of one time step, causes before effects.
// The monitors report the same clock in no particular order
class adapter_event_collector extends uvm_component;
  uvm_analysis_imp_rdi #(layer_event, adapter_event_collector) rdi_imp;
  uvm_analysis_imp_fdi #(layer_event, adapter_event_collector) fdi_imp;
  uvm_analysis_imp_message #(sideband_packet, adapter_event_collector)
      message_imp;
  uvm_analysis_imp_register #(adapter_register_event, adapter_event_collector)
      register_imp;
  uvm_analysis_imp_rdi_word #(layer_flit, adapter_event_collector) rdi_word_imp;
  uvm_analysis_imp_fdi_word #(layer_flit, adapter_event_collector) fdi_word_imp;

  adapter_link_state link;
  layer_link_status rdi_link;
  adapter_watcher watchers[$];

  `uvm_component_utils(adapter_event_collector)

  local layer_event rdi_events[$];
  local layer_event fdi_events[$];
  local sideband_packet messages[$];
  local adapter_register_event register_events[$];
  local adapter_register_event early_register_events[$];
  local layer_flit rdi_words[$];
  local layer_flit fdi_words[$];

  // Set after the first reset. The registers and the bus are ignored before
  // that
  local bit has_started;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rdi_imp = new("rdi_imp", this);
    fdi_imp = new("fdi_imp", this);
    message_imp = new("message_imp", this);
    register_imp = new("register_imp", this);
    rdi_word_imp = new("rdi_word_imp", this);
    fdi_word_imp = new("fdi_word_imp", this);
    link = adapter_link_state::type_id::create("link");
  endfunction

  virtual function void write_rdi(layer_event item);
    rdi_events.push_back(item);
  endfunction

  virtual function void write_fdi(layer_event item);
    fdi_events.push_back(item);
  endfunction

  virtual function void write_message(sideband_packet packet);
    `uvm_info("message", $sformatf("%s from %0t %s", packet.direction.name(),
                                   packet.start_time, packet.convert2string()),
              UVM_HIGH)
    messages.push_back(packet);
  endfunction

  virtual function void write_register(adapter_register_event item);
    register_events.push_back(item);
  endfunction

  virtual function void write_rdi_word(layer_flit word);
    rdi_words.push_back(word);
  endfunction

  virtual function void write_fdi_word(layer_flit word);
    fdi_words.push_back(word);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      follow_resets();
      follow_events();
    join
  endtask

  local task follow_resets();
    forever begin
      wait (rdi_link.in_reset);
      link.reset_began = $realtime;
      wait (!rdi_link.in_reset);
    end
  endtask

  local task follow_events();
    forever begin
      wait (rdi_events.size() != 0 || fdi_events.size() != 0 ||
            messages.size() != 0 || register_events.size() != 0 ||
            rdi_words.size() != 0 || fdi_words.size() != 0);
      uvm_wait_for_nba_region();
      hand_on();
    end
  endtask

  virtual function void extract_phase(uvm_phase phase);
    super.extract_phase(phase);
    hand_on();
  endfunction

  // Events of RDI cause all others, and the Adapter's request on RDI is the
  // last effect
  local function void hand_on();
    bit starts_now;
    foreach (rdi_events[i]) begin
      if (rdi_events[i].kind == LayerEventResetEnded) begin
        starts_now = 1;
        start_over();
      end
      if (rdi_events[i].kind inside {LayerEventStatusChanged, LayerEventTrainingChanged,
                                     LayerEventPresenceChanged})
        hand_on_rdi(rdi_events[i]);
    end
    if (!starts_now) keep_early_registers();
    if (has_started) begin
      foreach (register_events[i])
        foreach (watchers[w])
          watchers[w].note_register_event(register_events[i]);
      foreach (messages[i])
        foreach (watchers[w]) watchers[w].note_message(messages[i]);
      foreach (fdi_events[i]) hand_on_fdi(fdi_events[i]);
      foreach (rdi_events[i])
        if (rdi_events[i].kind != LayerEventStatusChanged)
          foreach (watchers[w]) watchers[w].note_rdi_event(rdi_events[i]);
      hand_on_words();
    end
    rdi_events.delete();
    fdi_events.delete();
    messages.delete();
    register_events.delete();
    rdi_words.delete();
    fdi_words.delete();
  endfunction

  // After a reset of the chip the registers may start before the controller
  local function void keep_early_registers();
    bit are_early = early_register_events.size() != 0;
    foreach (register_events[i])
      if (register_events[i].is_after_reset) are_early = rdi_link.in_reset;
    if (!are_early) return;
    early_register_events = {early_register_events, register_events};
    register_events.delete();
  endfunction

  local function void start_over();
    has_started = 1;
    link.restart();
    link.registers_survived = 1;
    register_events = {early_register_events, register_events};
    early_register_events.delete();
    foreach (register_events[i])
      if (register_events[i].is_after_reset) link.registers_survived = 0;
    foreach (watchers[w]) watchers[w].restart();
  endfunction

  local function void hand_on_rdi(layer_event item);
    logic [3:0] from = link.rdi;
    link.follow_rdi(item);
    if (link.rdi != from)
      foreach (watchers[w]) watchers[w].note_rdi_change(from, item);
  endfunction

  local function void hand_on_fdi(layer_event item);
    logic [3:0] from = link.fdi;

    // Events of the data clock may show a state before the event of that state
    // arrives
    if (item.kind inside {LayerEventStatusChanged, LayerEventRequestChanged})
      link.follow_fdi(item);
    foreach (watchers[w])
      if (item.kind == LayerEventStatusChanged) watchers[w].note_fdi_change(from, item);
      else watchers[w].note_fdi_event(item);
  endfunction

  // Word may pass the Adapter within one clock, so the side where it enters
  // is reported first
  local function void hand_on_words();
    foreach (watchers[w]) begin
      foreach (fdi_words[i])
        if (fdi_words[i].direction == LayerDirectionDownward)
          watchers[w].note_fdi_word(fdi_words[i]);
      foreach (rdi_words[i]) watchers[w].note_rdi_word(rdi_words[i]);
      foreach (fdi_words[i])
        if (fdi_words[i].direction == LayerDirectionUpward)
          watchers[w].note_fdi_word(fdi_words[i]);
    end
  endfunction
endclass
