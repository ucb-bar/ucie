// Publishes every change of the pins above the Protocol Layer
class protocol_user_monitor extends uvm_monitor;
  virtual protocol_user_if protocol_user_vif;
  uvm_analysis_port #(protocol_user_event) event_port;

  `uvm_component_utils(protocol_user_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_port = new("event_port", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual protocol_user_if)::get(this, "", "vif", protocol_user_vif))
      `uvm_fatal("no_interface", "no protocol_user_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      watch_control();
      watch_sent_words();
      watch_received_words();
    join
  endtask

  local task watch_control();
    user_pins_s past;
    bit was_in_reset = 1;
    forever begin
      user_pins_s now;
      @(protocol_user_vif.monitor_cb);
      now = protocol_user_vif.monitor_cb.pins;
      if (protocol_user_vif.monitor_cb.reset !== 0) begin
        if (!was_in_reset) publish(UserEventReset, past, now);
        was_in_reset = 1;
        past = '0;
        continue;
      end
      was_in_reset = 0;
      if (now.requests !== past.requests) publish(UserEventRequestsChanged, past, now);
      if (now.enables !== past.enables) publish(UserEventEnablesChanged, past, now);
      if (has_new_report(past.status, now.status))
        publish(UserEventReportRaised, past, now);
      past = now;
    end
  endtask

  local function bit has_new_report(user_status_s past, user_status_s now);
    return now.correctable_error && !past.correctable_error ||
           now.uncorrectable_error && !past.uncorrectable_error ||
           now.nonfatal_error && !past.nonfatal_error ||
           now.fatal_error && !past.fatal_error;
  endfunction

  local task watch_sent_words();
    int unsigned waited;
    int unsigned gap;
    logic [3:0] past_state;
    forever begin
      user_pins_s now;
      @(protocol_user_vif.monitor_transmit_cb);
      now = protocol_user_vif.monitor_transmit_cb.pins;
      if (protocol_user_vif.monitor_transmit_cb.reset === 0 && waited > 0 &&
          !now.word_valid) begin
        note_taken_back(now, past_state);
        waited = 0;
      end
      past_state = protocol_user_vif.monitor_transmit_cb.fdi_state;
      if (protocol_user_vif.monitor_transmit_cb.reset !== 0) begin
        waited = 0;
        gap = 0;
      end else if (!now.word_valid) gap++;
      else if (!now.word_ready) waited++;
      else begin
        publish(UserEventWordSent, now, now, waited, gap);
        waited = 0;
        gap = 0;
      end
    end
  endtask

  // User decides at the edge before the one that shows the change
  local function void note_taken_back(user_pins_s now, logic [3:0] state);
    if (!is_link_down(state))
      `uvm_error("user_word_held", $sformatf(
          "expected the user to hold its word in %s, actual taken back",
          status_name(state)))
    publish(UserEventWordWithdrawn, now, now, .state(state));
  endfunction

  local task watch_received_words();
    int unsigned gap;
    forever begin
      user_pins_s now;
      @(protocol_user_vif.monitor_receive_cb);
      now = protocol_user_vif.monitor_receive_cb.pins;
      if (protocol_user_vif.monitor_receive_cb.reset !== 0) gap = 0;
      else if (!now.received_valid) gap++;
      else begin
        publish(UserEventWordReceived, now, now, 0, gap);
        gap = 0;
      end
    end
  endtask

  local function void publish(user_event_e kind, user_pins_s past,
                              user_pins_s now, int unsigned waited = 0,
                              int unsigned gap = 0, logic [3:0] state = 0);
    protocol_user_event item = protocol_user_event::type_id::create("item");
    item.kind = kind;
    item.past = past;
    item.now = now;
    item.waited = waited;
    item.gap = gap;
    item.fdi_state = state;
    `uvm_info("event", item.convert2string(), UVM_HIGH)
    event_port.write(item);
  endfunction
endclass
