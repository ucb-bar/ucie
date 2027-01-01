// Registers drive the enables, the electrical idle and the termination, so each
// pin holds its level for at least one clock. A pin driven by logic may drop
// between two states that both hold it high, and the Lane floats during that
// time
class control_pin_checker extends uvm_component;
  localparam int unsigned LANE_PINS = $bits(lane_set_t) + 3;
  localparam int unsigned PINS = 2 * LANE_PINS + 3;
  typedef logic [PINS-1:0] pins_t;

  int unsigned levels_judged;

  local virtual word_port_if word_port_vif;
  local virtual control_if control_vif;
  local realtime clock_rose_at;
  local realtime reset_changed_at;

  `uvm_component_utils(control_pin_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual word_port_if)::get(this, "", "vif", word_port_vif))
      `uvm_fatal("missing_interface", "no word_port_if named vif")
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever @(posedge control_vif.clock) clock_rose_at = $realtime;
      forever @(control_vif.reset) reset_changed_at = $realtime;
      follow_pins();
    join
  endtask

  local function pins_t pins();
    return {word_port_vif.transmit_data_enable, word_port_vif.transmit_valid_enable,
            word_port_vif.transmit_track_enable, word_port_vif.transmit_clock_enable,
            word_port_vif.receive_data_enable, word_port_vif.receive_valid_enable,
            word_port_vif.receive_track_enable, word_port_vif.receive_clock_enable,
            control_vif.transmitters_idle, control_vif.receivers_idle,
            control_vif.has_termination};
  endfunction

  local task follow_pins();
    pins_t last = pins();
    realtime changed_at[PINS] = '{default: -1};
    forever begin
      pins_t now;
      realtime oldest = -1;
      @(word_port_vif.transmit_data_enable or word_port_vif.transmit_valid_enable or
        word_port_vif.transmit_track_enable or word_port_vif.transmit_clock_enable or
        word_port_vif.receive_data_enable or word_port_vif.receive_valid_enable or
        word_port_vif.receive_track_enable or word_port_vif.receive_clock_enable or
        control_vif.transmitters_idle or control_vif.receivers_idle or
        control_vif.has_termination);
      now = pins();
      foreach (now[i]) if (now[i] !== last[i]) begin
        if (changed_at[i] > oldest) oldest = changed_at[i];
        changed_at[i] = $realtime;
      end
      if (now !== last && oldest >= 0) judge_level(oldest, now, last);
      last = now;
    end
  endtask

  // Clock may rise in the same time step as the pin
  local function void judge_level(realtime began, pins_t now, pins_t last);
    realtime ended = $realtime;
    levels_judged++;
    fork
      begin
        #1ps;
        if (began >= clock_rose_at && reset_changed_at < clock_rose_at &&
            control_vif.reset === 0)
          `uvm_error("control_pin_holds", $sformatf(
              "expected each level for a clock, actual %0t of %h between %h",
              ended - began, last, now))
      end
    join_none
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("control_pins", $sformatf("%0d levels checked", levels_judged),
              UVM_LOW)
  endfunction
endclass
