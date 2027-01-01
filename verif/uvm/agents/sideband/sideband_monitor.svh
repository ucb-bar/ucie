// Monitors both directions of the link and checks every packet
class sideband_monitor extends uvm_monitor;
  sideband_config cfg;

  uvm_analysis_port #(sideband_packet) packet_port;

  // Same packets split by direction, for scoreboards
  uvm_analysis_port #(sideband_packet) from_remote_port;
  uvm_analysis_port #(sideband_packet) to_remote_port;

  sideband_packet_checker packet_checker;
  sideband_link_checker link_checker;
  sideband_channel_monitor channels[sideband_direction_e];

  uvm_analysis_imp #(sideband_packet, sideband_monitor) packet_imp;

  `uvm_component_utils(sideband_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_port = new("packet_port", this);
    from_remote_port = new("from_remote_port", this);
    to_remote_port = new("to_remote_port", this);
    packet_imp = new("packet_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (cfg.has_checks) begin
      packet_checker =
          sideband_packet_checker::type_id::create("packet_checker", this);
      packet_checker.checks_parity = cfg.checks_parity;
      packet_checker.checks_reserved_fields = cfg.checks_reserved_fields;
      link_checker =
          sideband_link_checker::type_id::create("link_checker", this);
      link_checker.cfg = cfg;
    end
    build_channel(SidebandDirectionFromRemote, "from_remote");
    build_channel(SidebandDirectionToRemote, "to_remote");
  endfunction

  local function void build_channel(sideband_direction_e direction,
                                    string name);
    if (cfg.transport == SidebandTransportSerial) begin
      sideband_serial_channel_monitor channel =
          sideband_serial_channel_monitor::type_id::create(name, this);
      if (!uvm_config_db #(virtual sideband_serial_if)::get(
              this, "", {name, "_vif"}, channel.sideband_serial_vif))
        `uvm_fatal("no_interface", {"no serial interface ", name, "_vif"})
      channels[direction] = channel;
    end else begin
      sideband_parallel_channel_monitor channel =
          sideband_parallel_channel_monitor::type_id::create(name, this);
      if (!uvm_config_db #(virtual sideband_parallel_if)::get(
              this, "", {name, "_vif"}, channel.sideband_parallel_vif))
        `uvm_fatal("no_interface", {"no parallel interface ", name, "_vif"})
      channels[direction] = channel;
    end
    channels[direction].cfg = cfg;
    channels[direction].direction = direction;
    channels[direction].link_checker = link_checker;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    foreach (channels[direction])
      channels[direction].packet_port.connect(packet_imp);
  endfunction

  virtual function void write(sideband_packet packet);
    if (!packet.is_clock_pattern &&
        (!cfg.checks_reserved_fields ||
         cfg.sends_reserved_bits && packet.direction == SidebandDirectionFromRemote))
      packet.drop_reserved_bits();
    `uvm_info("packet", {packet.direction.name(), " ",
                         packet.convert2string()}, UVM_HIGH)

    // Fields of a corrupted packet are not reliable, so such a packet
    // neither opens nor closes a request
    if (cfg.has_checks &&
        (packet.is_clock_pattern || packet_checker.check_packet(packet)))
      link_checker.check_packet(packet);
    packet_port.write(packet);
    if (packet.direction == SidebandDirectionFromRemote) from_remote_port.write(packet);
    else to_remote_port.write(packet);
  endfunction
endclass
