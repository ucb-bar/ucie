// Samples the data on the falling edge of the strobe and measures the framing
class sideband_serial_channel_monitor extends sideband_channel_monitor;
  virtual sideband_serial_if sideband_serial_vif;

  // In unit intervals. The strobe edges of a transfer are one unit interval
  // apart, so a longer time ends the transfer.
  localparam real LONGEST_STROBE_PERIOD = 1.5;

  // Part of a unit interval after the strobe edge in which a change of data
  // still belongs to that bit
  localparam real BIT_END = 0.9;

  local bit [63:0] shift_register;
  local int unsigned bits;
  local bit [63:0] header;
  local bit expects_data;
  local bit transfer_seen;
  local realtime last_strobe_rise;

  // Strobe also falls to 0 when the driver is enabled for the first time
  local bit is_strobed;
  local event word_finished;

  `uvm_component_utils(sideband_serial_channel_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      watch_strobe();
      watch_idle_data();
      watch_last_bit();
      collect_bits();
    join
  endtask

  local task watch_strobe();
    forever begin
      realtime elapsed;
      @(posedge sideband_serial_vif.strobe);
      if (sideband_serial_vif.strobe !== 1) continue;
      elapsed = $realtime - last_strobe_rise;
      if (transfer_seen && bits == 0) begin
        if (cfg.has_checks)
          link_checker.check_gap(direction, elapsed - cfg.unit_interval);
      end else if (bits != 0 &&
                   elapsed > LONGEST_STROBE_PERIOD * cfg.unit_interval) begin
        abandon_transfer();
      end
      last_strobe_rise = $realtime;
      transfer_seen = 1;
      is_strobed = 1;
    end
  endtask

  local function void abandon_transfer();
    if (cfg.has_checks) link_checker.check_word_length(direction, bits);
    bits = 0;
    expects_data = 0;
  endfunction

  local task collect_bits();
    forever begin
      @(negedge sideband_serial_vif.strobe);
      if (!is_strobed) continue;
      is_strobed = 0;
      if (bits == 0 && !expects_data) packet_start_time = last_strobe_rise;
      shift_register[bits] = sideband_serial_vif.data;
      bits++;
      if (bits == HEADER_BITS) begin
        bits = 0;
        if (cfg.has_checks)
          link_checker.check_word_length(direction, HEADER_BITS);
        finish_word();
        -> word_finished;
        if (expects_data && cfg.header_silence_limit != 0)
          fork
            drop_silent_header();
          join_none
      end
    end
  endtask

  local function void finish_word();
    if (expects_data) begin
      expects_data = 0;
      publish(header, shift_register);
    end else if (shift_register != CLOCK_PATTERN && carries_data(shift_register[4:0])) begin
      header = shift_register;
      expects_data = 1;
    end else publish(shift_register, 0);
  endfunction

  // Without this limit the next header would be interpreted as the missing data
  local task drop_silent_header();
    realtime header_end = last_strobe_rise;
    #(cfg.header_silence_limit);
    if (!expects_data || bits != 0 || last_strobe_rise != header_end) return;
    expects_data = 0;
    dropped_headers++;
    `uvm_info("header_dropped", $sformatf(
        "%s 0x%016h had no data within %0.3f ns", direction.name(), header,
        cfg.header_silence_limit), UVM_LOW)
  endtask

  // Data may only rise together with the strobe. The short delay is for edges
  // of strobe and data in the same time step.
  local task watch_idle_data();
    forever begin
      realtime rise;
      @(posedge sideband_serial_vif.data);
      if (sideband_serial_vif.data !== 1) continue;
      rise = $realtime;
      #(cfg.unit_interval / 4);
      if (cfg.has_checks)
        link_checker.check_idle_low(
            direction, last_strobe_rise >= rise ||
            rise - last_strobe_rise < BIT_END * cfg.unit_interval);
    end
  endtask

  // Last bit was sampled half a unit interval before its end
  local task watch_last_bit();
    forever begin
      @(word_finished);
      #(0.75 * cfg.unit_interval);
      if (cfg.has_checks && sideband_serial_vif.strobe === 0)
        link_checker.check_idle_low(direction, sideband_serial_vif.data === 0);
    end
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);

    // Run may end during a transfer
    if (bits != 0 && $realtime - last_strobe_rise >
        LONGEST_STROBE_PERIOD * cfg.unit_interval) abandon_transfer();
  endfunction
endclass
