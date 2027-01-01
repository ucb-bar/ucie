// More packets from undefined senders over FDI than a queue of the Adapter has
// entries, so that its pointers wrap around
class adapter_many_packets_sequence extends adapter_undefined_sender_sequence;
  localparam int unsigned PACKETS = 80;
  local bit was_answer;

  `uvm_object_utils(adapter_many_packets_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // Each packet ends the link
  virtual task body();
    repeat (PACKETS) begin
      layer_packet_sequence carrier =
          layer_packet_sequence::type_id::create("carrier");
      settle();
      carrier.packet =
          make_packet(p_sequencer.fdi_sequencer.cfg.config_location);
      carrier.start(p_sequencer.fdi_sequencer, this);
      #QUIET_TIME;
    end
    settle();
  endtask

  // Messages and completions have separate queues
  protected virtual function bit sends_answer();
    was_answer = $urandom_range(3) ? !was_answer : was_answer;
    return was_answer;
  endfunction
endclass
