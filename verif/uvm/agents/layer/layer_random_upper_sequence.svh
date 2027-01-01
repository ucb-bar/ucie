// Brings the link up, transfers data and visits every state. Ends with the link
// in Active.
class layer_random_upper_sequence extends layer_base_sequence;
  rand int unsigned steps;
  constraint moderate_length_c { steps inside {[10:25]}; }

  int unsigned sleep_most = 100;

  // Cleared for a block without these pins, or if another sequence drives them
  bit has_data = 1;
  bit has_config = 1;

  // Cleared for a design whose Upper Layer never requests L1 or L2
  bit has_power_management = 1;

  `uvm_object_utils(layer_random_upper_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    state_status_e reached;
    bit is_done;
    fork
      begin
        use_link();
        is_done = 1;
      end
      while (!is_done) begin
        wait (is_done || p_sequencer.link.in_reset);
        if (!is_done) return_from_reset();
      end
    join
    request_state(RequestActive, reached);
  endtask

  local task use_link();
    fork
      visit_states();
      if (has_data) repeat (steps) send_burst();
      if (has_config) repeat (steps) send_random_packet();
      repeat (steps) hold_clock();
    join
  endtask

  // Reset ends every request, while data may still be pending
  local task return_from_reset();
    state_status_e reached;
    p_sequencer.link.wait_for_reset_exit();
    request_state(RequestActive, reached);
  endtask

  local task pause();
    #($urandom_range(sleep_most) * 1ns);
  endtask

  local task visit_states();
    state_status_e reached;
    repeat (steps) begin
      pause();
      randcase
        6: request_state(RequestActive, reached);
        3: request_state(RequestRetrain, reached);
        2: if (has_power_management)
          request_state($urandom_range(1) ? RequestL1 : RequestL2, reached);
        2: request_state(RequestLinkReset, reached);
        2: request_state(RequestDisabled, reached);
        1: request_state(RequestNop, reached);
        1: raise_link_error();
        1: change_mind();
      endcase
    end
    request_state(RequestActive, reached);
  endtask

  // Requests Active and then a different state before Active is reached
  local task change_mind();
    state_status_e reached;
    layer_seq_item early = make_item(LayerOperationRequestState);
    early.goal = RequestActive;
    give(early);
    pause();
    request_state($urandom_range(1) ? RequestLinkReset : RequestDisabled,
                  reached);
  endtask

  local task send_burst();
    layer_data_sequence burst = layer_data_sequence::type_id::create("burst");
    if (!burst.randomize()) `uvm_fatal("randomize", "burst")
    burst.start(p_sequencer, this);
    pause();
  endtask

  local task send_random_packet();
    layer_packet_sequence packet =
        layer_packet_sequence::type_id::create("packet");
    packet.start(p_sequencer, this);
    pause();
  endtask

  local task hold_clock();
    layer_seq_item item = make_item(LayerOperationHoldClock);
    give(item);
    item.wait_finished();
    pause();
  endtask
endclass
