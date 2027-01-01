// Sends packets bit 0 first, with the header and the data as two transfers
class sideband_serial_driver extends sideband_driver;
  virtual sideband_serial_if sideband_serial_vif;

  localparam int unsigned TRUNCATED_BITS = 40;
  localparam int unsigned STRAY_BITS = 4;

  local realtime transfer_end;

  `uvm_component_utils(sideband_serial_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual sideband_serial_if)::get(
            this, "", "from_remote_vif", sideband_serial_vif))
      `uvm_fatal("no_interface", "no serial interface from_remote_vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    sideband_serial_vif.drives = 1;
    super.run_phase(phase);
  endtask

  virtual task send(sideband_packet packet);
    int unsigned gap = cfg.minimum_gap;
    if (packet.is_clock_pattern) begin
      wait_gap(gap);
      send_word(CLOCK_PATTERN);
      return;
    end
    if (packet.error == SidebandErrorShortGap) wait_gap(gap / 2);
    else wait_gap(gap + packet.header_gap);
    if (packet.error == SidebandErrorTruncatedPacket) begin
      send_word(packet.pack_header(), TRUNCATED_BITS);
      return;
    end
    send_word(packet.pack_header());
    if (packet.error == SidebandErrorDataHighWhenIdle) disturb_idle_data();
    if (carries_data(packet.opcode) && packet.error != SidebandErrorMissingData) begin
      wait_gap(gap + packet.data_gap);
      send_word(packet.pack_data());
    end
  endtask

  // Returns one bit time before the next transfer may start. send_word() needs
  // this time to enable the strobe.
  local task wait_gap(int unsigned gap);
    do @(sideband_serial_vif.data_cb);
    while ($realtime - transfer_end < (gap - 1.5) * cfg.unit_interval);
  endtask

  local task send_word(bit [63:0] word, int unsigned bits = HEADER_BITS);
    @(sideband_serial_vif.strobe_cb);
    sideband_serial_vif.strobe_cb.strobe_enable <= 1;
    for (int unsigned i = 0; i < bits; i++) begin
      @(sideband_serial_vif.data_cb);
      sideband_serial_vif.data_cb.data_out <= word[i];
    end
    @(sideband_serial_vif.strobe_cb);
    sideband_serial_vif.strobe_cb.strobe_enable <= 0;
    @(sideband_serial_vif.data_cb);
    sideband_serial_vif.data_cb.data_out <= 0;
    transfer_end = $realtime;
  endtask

  local task disturb_idle_data();
    repeat (STRAY_BITS) @(sideband_serial_vif.data_cb);
    sideband_serial_vif.data_cb.data_out <= 1;
    repeat (STRAY_BITS) @(sideband_serial_vif.data_cb);
    sideband_serial_vif.data_cb.data_out <= 0;
  endtask
endclass
