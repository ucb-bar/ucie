// Both sides act at random for some time. The link has to work afterwards.
class protocol_random_sequence extends protocol_base_sequence;
  rand int unsigned nanoseconds;
  constraint a_while_c { nanoseconds inside {[5_000:40_000]}; }

  // Maximum time between two changes of the state, for each side
  int unsigned adapter_sleep_most = 6000;
  int unsigned user_sleep_most = 1500;

  localparam int unsigned SLEEP_LEAST = 50;

  `uvm_object_utils(protocol_random_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    protocol_user_random_sequence user =
        protocol_user_random_sequence::type_id::create("user");
    layer_random_lower_sequence adapter =
        layer_random_lower_sequence::type_id::create("adapter");

    // On FDI the Adapter only sends register completions, and this block makes
    // no requests
    adapter.has_config = 0;
    adapter.state_sleep_most = $urandom_range(adapter_sleep_most, SLEEP_LEAST);
    user.request_sleep_most = $urandom_range(user_sleep_most, SLEEP_LEAST);
    fork
      user.start(p_sequencer.protocol_user_sequencer, this);
      adapter.start(p_sequencer.fdi_sequencer, this);
      begin
        #(nanoseconds * 1ns);
        user.stop();
        adapter.stop();
      end
    join
    settle();
  endtask
endclass
