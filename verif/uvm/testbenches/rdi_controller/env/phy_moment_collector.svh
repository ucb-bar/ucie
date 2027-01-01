// Forwards the reports of the RDI and sideband monitors for one clock, always
// with the messages first. The monitors have no fixed order. A checker that
// receives the new state first could match a request of the same clock with an
// exchange that has ended
class phy_moment_collector extends uvm_component;
  uvm_analysis_imp_event #(layer_event, phy_moment_collector) event_imp;
  uvm_analysis_imp_message #(sideband_packet, phy_moment_collector) message_imp;
  uvm_analysis_imp_left #(sideband_packet, phy_moment_collector) left_imp;

  // Messages as the block sends or accepts them, and as they leave the die
  uvm_analysis_port #(sideband_packet) message_port;
  uvm_analysis_port #(sideband_packet) left_port;
  uvm_analysis_port #(layer_event) event_port;

  local layer_event events[$];
  local sideband_packet messages[$];
  local sideband_packet left[$];

  `uvm_component_utils(phy_moment_collector)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
    message_imp = new("message_imp", this);
    left_imp = new("left_imp", this);
    message_port = new("message_port", this);
    left_port = new("left_port", this);
    event_port = new("event_port", this);
  endfunction

  virtual function void write_event(layer_event item);
    events.push_back(item);
  endfunction

  virtual function void write_message(sideband_packet packet);
    messages.push_back(packet);
  endfunction

  virtual function void write_left(sideband_packet packet);
    left.push_back(packet);
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      wait (events.size() != 0 || messages.size() != 0 || left.size() != 0);
      settle();
    end
  endtask

  // For a checker that evaluates each clock and needs all reports of that clock
  // first
  task settle();
    uvm_wait_for_nba_region();
    hand_on();
  endtask

  virtual function void extract_phase(uvm_phase phase);
    super.extract_phase(phase);
    hand_on();
  endfunction

  local function void hand_on();
    while (messages.size() != 0) message_port.write(messages.pop_front());
    while (left.size() != 0) left_port.write(left.pop_front());
    while (events.size() != 0) event_port.write(events.pop_front());
  endfunction
endclass
