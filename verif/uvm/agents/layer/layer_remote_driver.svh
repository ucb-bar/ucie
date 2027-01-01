// Sends the packets of the sideband remote over a configuration bus, so that
// the same remote sequences work for a design without sideband wires
class layer_remote_driver extends sideband_driver;
  layer_sequencer bus_sequencer;

  `uvm_component_utils(layer_remote_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task send(sideband_packet packet);
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");

    // PHY in reset receives nothing and forwards nothing after the reset
    if (bus_sequencer.link.in_reset && bus_sequencer.link.has_run) return;
    packet.location = bus_sequencer.cfg.config_location;
    packet.set_route();
    carrier.packet = packet;
    carrier.start(bus_sequencer);
  endtask
endclass
