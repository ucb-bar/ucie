// Delays of the PHY's messages in its sideband queue, and the number of
// training messages between those of RDI. Randomized once per run
class sideband_queue_config extends uvm_object;
  random_delay leaving_delay;
  random_delay training_delay;
  int unsigned training_word_percent;
  int unsigned training_words_most;
  int unsigned ready_percent = 80;

  // Training and the block alternate if both have a message waiting
  bit takes_turns;

  // Probability that a packet of the Adapter is sent before a message
  int unsigned adapter_packet_percent;

  // Capacity of the queue. A test may reduce it
  localparam int unsigned DEPTH = 4;
  int unsigned depth = DEPTH;

  localparam int unsigned FEW_CLOCKS = 8;
  localparam int unsigned PACKET_CLOCKS = 120;
  localparam int unsigned PACKETS_MOST = 3;
  localparam int unsigned RARELY = 1;

  // Packet has 64 bits and 32 UI low follow it, at one clock per bit
  localparam int unsigned WIRE_CLOCKS = 96;

  `uvm_object_utils(sideband_queue_config)

  function new(string name = "");
    super.new(name);
    leaving_delay = random_delay::type_id::create("leaving_delay");
    training_delay = random_delay::type_id::create("training_delay");
  endfunction

  // If the training always has messages, the queue is never empty
  function void vary_habits();
    randcase
      1: leaving_delay.set_range(1, FEW_CLOCKS);
      1: leaving_delay.set_range(1, PACKET_CLOCKS);
      1: leaving_delay.set_range(PACKET_CLOCKS, PACKETS_MOST * PACKET_CLOCKS);
    endcase
    training_delay.set_range(leaving_delay.minimum, leaving_delay.maximum);
    training_words_most = $urandom_range(DEPTH - 1, 1);
    randcase
      1: training_word_percent = 0;
      1: training_word_percent = RARELY;
      1: training_word_percent = 100;
    endcase

    // For a test that needs messages behind those of RDI
    if ($test$plusargs("training_talks")) begin
      training_word_percent = 100;
      training_words_most = DEPTH - 1;
    end
    `uvm_info("queue", $sformatf(
        "each word takes %0d to %0d clocks, training %0d percent, most %0d",
        leaving_delay.minimum, leaving_delay.maximum, training_word_percent,
        training_words_most), UVM_LOW)
  endfunction

  // Sets the wires to the full speed of the spec. A training message may have a
  // second packet with its data, and at most one request and one response of
  // the training are in the queue. The Adapter's packets share the wires
  function void keep_wire_speed();
    leaving_delay.set_range(WIRE_CLOCKS, WIRE_CLOCKS);
    training_delay.set_range(WIRE_CLOCKS, 2 * WIRE_CLOCKS);
    training_word_percent = 0;
    training_words_most = 2;
    takes_turns = 1;
    adapter_packet_percent = 100;
    `uvm_info("queue", "wires of the spec, which the Adapter shares", UVM_LOW)
  endfunction

  function int unsigned draw_leaving_time(bit is_of_block);
    int unsigned clocks = is_of_block ? leaving_delay.draw()
                                      : training_delay.draw();
    if (happens(adapter_packet_percent))
      clocks += WIRE_CLOCKS * $urandom_range(2, 1);
    return clocks;
  endfunction

  // Includes the maximum number of messages ahead in the queue
  function int unsigned longest_wait();
    int unsigned word = leaving_delay.maximum > training_delay.maximum ?
                        leaving_delay.maximum : training_delay.maximum;
    if (adapter_packet_percent != 0) word += 2 * WIRE_CLOCKS;
    return DEPTH * (word + FEW_CLOCKS);
  endfunction
endclass
