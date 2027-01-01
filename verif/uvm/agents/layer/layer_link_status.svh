// State of the interface as last seen by the monitor, for sequences that
// wait for it
class layer_link_status extends uvm_object;
  logic [3:0] status;
  realtime    status_since;
  logic [3:0] request;
  bit         is_present;
  bit         is_training;
  bit         asks_linkerror;
  bit         shows_training_error;

  bit         wants_receiver;

  // Stall was acknowledged in Active, and its result is not known yet
  bit         is_leaving;

  // When the Lower Layer last asserted and deasserted pl_stallreq. The Upper
  // Layer may take any time to respond.
  bit         asks_for_stall;
  realtime    stall_asked_at;
  realtime    stall_released_at;

  // lp_stallack has fallen as well
  bit         has_stall_ended;
  bit         in_reset = 1;
  bit         has_run;

  link_speed_s speed;

  // Interface above the Upper Layer is still in Active. Only a testbench
  // that monitors that interface sets this bit.
  bit is_up_above;

  // Data checker still permits words in LinkError
  bit may_show_words;

  // Start time of each request, or of its end, without a response
  local realtime unanswered[layer_event_e];

  // Length and the end of the last completed wait
  local realtime last_response_time;
  local realtime last_answer_time;

  // Clocks in which the Upper Layer had a credit for a sideband packet
  int unsigned clocks_with_credit;

  // Packets of the Upper Layer whose credit the driver has not returned yet
  int unsigned credits_owed;

  // Lengths in phases of packets with a corrupted header that the driver
  // has started. Their opcode may announce a different length.
  int unsigned spoiled_lengths[$];

  `uvm_object_utils(layer_link_status)

  function new(string name = "");
    super.new(name);
  endfunction

  task wait_for_status(state_status_e wanted);
    wait (status === wanted && !in_reset);
  endtask

  function void note_handshake(layer_event_e kind, logic request,
                               logic acknowledge);
    if (request !== acknowledge) begin
      if (!unanswered.exists(kind)) unanswered[kind] = $realtime;
    end else if (unanswered.exists(kind)) begin
      last_response_time = $realtime - unanswered[kind];
      last_answer_time = $realtime;
      unanswered.delete(kind);
    end
  endfunction

  // Response this recent may not have crossed the clock domains yet
  function bit has_waited(realtime limit, realtime crossing_time);
    foreach (unanswered[kind])
      if ($realtime - unanswered[kind] >= limit) return 1;
    return last_response_time >= limit && $realtime - last_answer_time <= crossing_time;
  endfunction

  function bit is_coming_up();
    return is_training && is_link_down(status) && !in_reset;
  endfunction

  task wait_for_training();
    wait (is_training && is_link_down(status) && !in_reset);
  endtask

  task wait_for_training_end();
    wait (!is_training || !is_link_down(status) || in_reset);
  endtask

  task wait_for_link_end();
    wait (!is_present && !is_training || in_reset);
  endtask

  task wait_for_reset_exit();
    wait (!in_reset);
  endtask
endclass
