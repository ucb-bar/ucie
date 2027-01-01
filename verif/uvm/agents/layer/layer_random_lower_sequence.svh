// Generates link events in parallel to a Lower Layer that responds to requests
// automatically. Runs until stop() is called.
class layer_random_lower_sequence extends layer_base_sequence;
  localparam int unsigned BURST_FLITS_MOST = 20;

  int unsigned sleep_most = 1000;

  // Maximum time between two changes of state. A link with a longer
  // bring-up needs a higher value.
  int unsigned state_sleep_most = 1000;

  // Cleared if another sequence uses the configuration bus
  bit has_config = 1;

  local bit is_stopped;

  `uvm_object_utils(layer_random_lower_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  function void stop();
    is_stopped = 1;
  endfunction

  virtual task body();
    bit has_receiver = p_sequencer.cfg.config_location == SidebandLocationFdi;
    fork
      while (!is_stopped) change_state();
      while (!is_stopped) report_error();
      while (!is_stopped) send_burst();
      while (has_config && !is_stopped) send_random_packet();
      while (!is_stopped) hold_clock();
      while (!is_stopped) stall_only();
      while (has_receiver && !is_stopped) reopen_receiver();
    join
  endtask

  local task pause(int unsigned most = sleep_most);
    #($urandom_range(most) * 1ns);
  endtask

  // After the end of the test the link may never reach a state in which the
  // item can finish
  local task wait_or_stop(layer_seq_item item);
    fork begin
      fork
        item.wait_finished();
        wait (is_stopped);
      join_any
      disable fork;
    end join
  endtask

  local task change_state();
    layer_seq_item item = make_item(LayerOperationEnterState);
    pause(state_sleep_most);
    p_sequencer.link.wait_for_reset_exit();
    if (is_stopped) return;
    give(item);
    wait_or_stop(item);
  endtask

  local task report_error();
    layer_seq_item item = make_item(LayerOperationReportError);
    pause();
    if (is_stopped) return;
    give(item);
    wait_or_stop(item);
  endtask

  local task hold_clock();
    layer_seq_item item = make_item(LayerOperationHoldClock);
    pause();
    if (is_stopped) return;
    give(item);
    wait_or_stop(item);
  endtask

  local task stall_only();
    layer_seq_item item = make_item(LayerOperationStallOnly);
    pause();
    if (is_stopped) return;
    give(item);
    wait_or_stop(item);
  endtask

  // Closes the Protocol Layer's receiver while the link stays in Active
  local task reopen_receiver();
    layer_seq_item item = make_item(LayerOperationReopenReceiver);
    pause();
    if (is_stopped) return;
    give(item);
    wait_or_stop(item);
  endtask

  local task send_burst();
    layer_seq_item last;
    repeat ($urandom_range(BURST_FLITS_MOST)) send_flit(last);
    if (last != null) wait_or_stop(last);
    pause();
  endtask

  local task send_random_packet();
    layer_packet_sequence packet =
        layer_packet_sequence::type_id::create("packet");
    packet.start(p_sequencer, this);
    pause();
  endtask
endclass
