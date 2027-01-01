// Packets that the Protocol Layer may not send, without a gap between them, so
// that the next one of a kind arrives as the one before it leaves its queue
class adapter_packet_burst_sequence extends adapter_undefined_sender_sequence;
  localparam int unsigned BURSTS = 15;
  localparam int unsigned PACKETS_LEAST = 3;
  localparam int unsigned PACKETS_MOST = 8;

  `uvm_object_utils(adapter_packet_burst_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (BURSTS) begin
      settle();
      repeat ($urandom_range(PACKETS_MOST, PACKETS_LEAST)) begin
        layer_packet_sequence carrier =
            layer_packet_sequence::type_id::create("carrier");
        carrier.packet =
            make_packet(p_sequencer.fdi_sequencer.cfg.config_location);
        carrier.packet.header_gap = 0;
        carrier.packet.data_gap = 0;
        carrier.start(p_sequencer.fdi_sequencer, this);
      end
      #QUIET_TIME;
    end
    settle();
  endtask

  // Mostly completions, which wait behind a message
  protected virtual function bit sends_answer();
    return $urandom_range(3) != 0;
  endfunction
endclass
