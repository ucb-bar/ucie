class reserved_bits_sequence extends sideband_register_sequence;
  `uvm_object_utils(reserved_bits_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // Reserved bits in the address, the byte enables and the route stay 0,
  // because the remote refuses such a request
  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = super.make_request(free_tag);
    request_header_s spare = '0;
    packet.poison = 0;
    packet.fill_reserved_bits();
    spare.reserved_high = '1;
    spare.reserved_middle = '1;
    spare.reserved_low = '1;
    packet.reserved_header &= spare;
    return packet;
  endfunction
endclass

// Requests of the local Adapter with reserved header bits set, which "must be
// ignored". So each one reaches the remote unchanged and gets its completion.
// Reserved opcodes, priority packets and management packets aren't covered. The
// local Adapter sends only kinds that the link supports, and the proof of the
// Adapter checks that
class reserved_bits_test extends link_up_test;
  localparam int unsigned ROUNDS = 6;
  localparam int unsigned ACCESSES = 6;

  `uvm_component_utils(reserved_bits_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.monitor.packet_checker.checks_reserved_fields = 0;
    env.adapter.monitor.packet_checker.checks_reserved_fields = 0;
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (ROUNDS) begin
      reserved_bits_sequence access =
          reserved_bits_sequence::type_id::create("access");
      if (!access.randomize() with {accesses == ACCESSES;})
        `uvm_fatal("randomize_failed", "accesses")
      access.start(env.adapter_messages.bus.sequencer);
      exchange_data();
    end
  endtask
endclass
