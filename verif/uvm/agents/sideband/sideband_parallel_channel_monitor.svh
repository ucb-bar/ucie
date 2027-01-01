// Publishes a packet in each clock with valid and ready. The start time of a
// packet is the first clock in which it was offered.
class sideband_parallel_channel_monitor extends sideband_channel_monitor;
  virtual sideband_parallel_if sideband_parallel_vif;

  local bit was_offered;

  `uvm_component_utils(sideband_parallel_channel_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(sideband_parallel_vif.monitor_cb);
      if (sideband_parallel_vif.monitor_cb.reset !== 0) begin
        if (cfg.has_checks) link_checker.forget_history();
        was_offered = 0;
      end else if (sideband_parallel_vif.monitor_cb.valid === 1) take_offer();
      else was_offered = 0;
    end
  endtask

  local function void take_offer();
    bit [63:0] header, data;
    bit is_taken = sideband_parallel_vif.monitor_cb.ready === 1;
    bit is_lost = !is_taken && cfg.receiver_drops_refused &&
                  direction == SidebandDirectionFromRemote;
    if (!was_offered) packet_start_time = $realtime;
    was_offered = !is_taken && !is_lost;
    if (was_offered) return;
    {data, header} = sideband_parallel_vif.monitor_cb.packet;

    // Upper half has no meaning in a packet without data
    publish(header, carries_data(header[4:0]) ? data : 0, is_lost);
  endfunction
endclass
