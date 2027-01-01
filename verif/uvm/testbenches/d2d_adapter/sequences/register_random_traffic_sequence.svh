// Remote and the Protocol Layer send random requests at the same time,
// while software reads continuously and uses the mailbox
class register_random_traffic_sequence extends register_base_sequence;
  localparam int unsigned REQUESTS = 600;
  localparam int unsigned MAILBOX_ACCESSES = 60;
  localparam int unsigned READERS = 2;

  local bit is_over;

  `uvm_object_utils(register_random_traffic_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    fork
      begin
        fork
          send_random_requests(p_sequencer.remote_sequencer);
          send_random_requests(p_sequencer.software_sequencer);
          repeat (MAILBOX_ACCESSES) use_mailbox();
        join
        is_over = 1;
      end
      keep_bus_busy();
    join
    settle();
  endtask

  local task send_random_requests(sideband_sequencer side);
    register_random_packet_sequence traffic =
        register_random_packet_sequence::type_id::create("traffic");
    if (!traffic.randomize() with {accesses == REQUESTS;})
      `uvm_fatal("randomize", "random requests")
    traffic.model = model;
    traffic.start(side, this);
  endtask

  local task keep_bus_busy();
    fork begin
      for (int unsigned i = 0; i < READERS; i++)
        fork
          read_all_the_time();
        join_none
      wait fork;
    end join
  endtask

  local task read_all_the_time();
    while (!is_over) begin
      word_t word;
      access(0, model.pick_register(0).get_address(), word);
    end
  endtask
endclass
