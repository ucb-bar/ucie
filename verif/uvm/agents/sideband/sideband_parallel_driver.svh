// Sends whole packets and accepts those of the design with a random ready
class sideband_parallel_driver extends sideband_driver;
  virtual sideband_parallel_if sideband_parallel_vif;
  virtual sideband_parallel_if to_remote_vif;

  local realtime last_clock_time;

  `uvm_component_utils(sideband_parallel_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual sideband_parallel_if)::get(
            this, "", "from_remote_vif", sideband_parallel_vif))
      `uvm_fatal("no_interface", "no parallel interface from_remote_vif")
    if (!uvm_config_db #(virtual sideband_parallel_if)::get(
            this, "", "to_remote_vif", to_remote_vif))
      `uvm_fatal("no_interface", "no parallel interface to_remote_vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    sideband_parallel_vif.sender_cb.valid <= 0;
    sideband_parallel_vif.sender_cb.packet <= 0;
    fork
      send_items();
      drive_ready();
    join
  endtask

  virtual task send(sideband_packet packet);
    if (packet.is_clock_pattern) begin
      `uvm_error("transport", "a clock pattern needs the serial link")
      return;
    end

    // Packet may arrive between two clocks, and pins only change at a clock
    // edge
    if ($realtime != last_clock_time) next_clock();
    for (int unsigned i = 0; i < packet.header_gap && !is_link_down; i++)
      next_clock();
    while (sideband_parallel_vif.reset !== 0) next_clock();
    if (is_link_down) return;
    sideband_parallel_vif.sender_cb.valid <= 1;
    sideband_parallel_vif.sender_cb.packet <= {upper_half(packet), packet.pack_header()};

    // Reset drops the packet, as on the wires
    do next_clock();
    while (!cfg.receiver_drops_refused && sideband_parallel_vif.sender_cb.ready !== 1 &&
           sideband_parallel_vif.reset === 0 && !is_link_down);
    sideband_parallel_vif.sender_cb.valid <= 0;
  endtask

  // Without data the upper half has no meaning and may still contain the
  // previous packet
  local function bit [63:0] upper_half(sideband_packet packet);
    if (cfg.sends_reserved_bits && !carries_data(packet.opcode))
      return {$urandom, $urandom};
    return packet.pack_data();
  endfunction

  local task next_clock();
    @(sideband_parallel_vif.sender_cb);
    last_clock_time = $realtime;
  endtask

  local task drive_ready();
    forever begin
      @(to_remote_vif.receiver_cb);
      to_remote_vif.receiver_cb.ready <= to_remote_vif.reset === 0 &&
          happens(cfg.ready_percent);
    end
  endtask
endclass
