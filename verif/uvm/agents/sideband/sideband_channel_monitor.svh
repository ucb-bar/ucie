// Samples one direction and converts it into packets
virtual class sideband_channel_monitor extends uvm_monitor;
  sideband_config cfg;
  sideband_direction_e direction;
  sideband_link_checker link_checker;

  uvm_analysis_port #(sideband_packet) packet_port;

  // Start of the current packet, for a monitor of a serial bus
  protected realtime packet_start_time;

  // Number of headers whose data did not arrive within the configured limit
  int unsigned dropped_headers;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_port = new("packet_port", this);
  endfunction

  protected function void publish(bit [63:0] header, bit [63:0] data,
                                  bit was_refused = 0);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    packet.location = SidebandLocationLink;
    packet.direction = direction;
    packet.is_clock_pattern = header == CLOCK_PATTERN;
    packet.unpack_bits(header, data);
    packet.was_refused = was_refused;
    packet.start_time = packet_start_time;
    packet_port.write(packet);
  endfunction
endclass
