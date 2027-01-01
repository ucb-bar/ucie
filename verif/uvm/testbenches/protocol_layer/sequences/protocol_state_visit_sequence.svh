// Enters one state with the clock request of the block still pending,
// acknowledges it there and stays. The block requests the clock only once after
// each reset.
class protocol_state_visit_sequence extends protocol_base_sequence;
  state_status_e place;
  bit in_stall;

  // Test may reset the design from here on
  event is_done;

  // Long enough for an offered word to reach the pins
  localparam int unsigned QUIET_CLOCKS = 40;

  // Previous request for Active may be visible for two more clocks, and an
  // Adapter that responds immediately would leave the state again
  localparam int unsigned MOVE_LEAST = 4;
  localparam int unsigned MOVE_MOST = 12;

  `uvm_object_utils(protocol_state_visit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    layer_config usual;
    if (!$cast(usual, adapter.clone())) `uvm_fatal("clone", "adapter")
    set_enables('1);
    p_sequencer.permission.set_entry(StatusActive, 1);
    set_request(UserRequestActive, 1);
    wait_for_status(StatusActive);
    adapter.ends_itself_percent = 0;
    adapter.linkreset_ends_itself_percent = 0;
    adapter.transition_delay.set_range(MOVE_LEAST, MOVE_MOST);

    // Retrain may only end in Active. The other states wait for the user.
    if (place == StatusRetrain)
      p_sequencer.permission.set_entry(StatusActive, 0);
    else if (place != StatusActive) set_request(UserRequestActive, 0);
    if (place != StatusActive) command_adapter(place);
    wait_for_status(place);
    adapter.withholds_wake = 0;
    #(p_sequencer.cfg.patience());
    adapter.ends_itself_percent = usual.ends_itself_percent;
    adapter.linkreset_ends_itself_percent = usual.linkreset_ends_itself_percent;
    adapter.transition_delay.copy(usual.transition_delay);
    if (in_stall) stay_in_stall();
    else if (place == StatusActive) leave_word_waiting();
    else ->is_done;
  endtask

  // Only the reset ends the stall
  local task stay_in_stall();
    p_sequencer.fdi_sequencer.cfg.holds_stall = 1;
    fork
      stall();
      begin
        wait (p_sequencer.fdi_sequencer.link.asks_for_stall);
        #($urandom_range(QUIET_CLOCKS) * p_sequencer.cfg.clock_period);
        ->is_done;
      end
    join
    p_sequencer.fdi_sequencer.cfg.holds_stall = 0;
  endtask

  // Reset occurs while the word is offered
  local task leave_word_waiting();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    int unsigned usual_ready = adapter.ready_percent;
    adapter.ready_percent = 0;
    fork
      send_words(2);
      begin
        #(QUIET_CLOCKS * p_sequencer.cfg.transmit_period);
        ->is_done;
        #(QUIET_CLOCKS * p_sequencer.cfg.clock_period);
        adapter.ready_percent = usual_ready;
      end
    join
  endtask
endclass
