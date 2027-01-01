// Word waits at the start of LinkError. The first stall after the return to
// Active is acknowledged and held.
class protocol_quick_linkerror_sequence extends protocol_base_sequence;
  localparam int unsigned ROUNDS = 30;
  localparam int unsigned HARDLY_READY = 5;
  localparam int unsigned DISTANCE_MOST = 6;
  localparam int unsigned HOLD_MOST = 200;

  local bit is_finished;

  `uvm_object_utils(protocol_quick_linkerror_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    hurry();
    set_request(UserRequestActive, 1);
    fork
      while (!is_finished) send_words(1);
      begin
        repeat (ROUNDS) return_from_linkerror();
        is_finished = 1;
      end
    join
    settle();
  endtask

  local task return_from_linkerror();
    wait_for_status(StatusActive);
    #($urandom_range(DISTANCE_MOST) * 1ns);
    command_adapter(StatusLinkError);
    wait_for_status(StatusLinkError);
    wait_for_status(StatusActive);
    hold_stall($urandom_range(HOLD_MOST));
  endtask

  local function void hurry();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    adapter.ready_percent = HARDLY_READY;
    adapter.acknowledge_delay.set_range(0, 0);
    adapter.transition_delay.set_range(0, 0);
    adapter.request_delay.set_range(0, 0);
    adapter.training_delay.set_range(0, 0);
  endfunction
endclass
