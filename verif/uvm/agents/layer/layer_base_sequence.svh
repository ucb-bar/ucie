// Common steps for the other sequences
virtual class layer_base_sequence extends uvm_sequence #(layer_seq_item);
  `uvm_declare_p_sequencer(layer_sequencer)

  function new(string name = "");
    super.new(name);
  endfunction

  // Driver discards items that arrive during reset
  virtual task pre_start();
    super.pre_start();
    p_sequencer.link.wait_for_reset_exit();
  endtask

  protected function layer_seq_item make_item(layer_operation_e operation);
    layer_seq_item item = layer_seq_item::type_id::create("item");
    if (!item.randomize() with {this.operation == local::operation;
                                data.size() == 0;})
      `uvm_fatal("randomize", operation.name())
    return item;
  endfunction

  protected task give(layer_seq_item item);
    start_item(item);
    finish_item(item);
  endtask

  // Returns once the link has reached the state, or a state in which the
  // request has no meaning
  protected task request_state(state_request_e goal,
                               output state_status_e final_status,
                               input bit takes_back = 0);
    layer_seq_item item = make_item(LayerOperationRequestState);
    item.goal = goal;
    item.takes_back = takes_back;
    give(item);
    item.wait_finished();
    final_status = item.final_status;
  endtask

  protected task raise_link_error();
    layer_seq_item item = make_item(LayerOperationRaiseLinkError);
    give(item);
    item.wait_finished();
  endtask

  // Returns before the Flit has been transferred
  protected task send_flit(output layer_seq_item item);
    int unsigned bytes = p_sequencer.cfg.flit_bytes();
    item = layer_seq_item::type_id::create("item");
    if (!item.randomize() with {operation == LayerOperationSendData; data.size() == bytes;})
      `uvm_fatal("randomize", "Flit")
    give(item);
  endtask

  protected task send_packet(sideband_packet packet, bit is_from_old_link = 0,
                             int unsigned phases_in_reset = 0,
                             bit outlasts_training_start = 0);
    layer_seq_item item = make_item(LayerOperationSendConfig);
    item.packet = packet;
    item.is_from_old_link = is_from_old_link;
    item.phases_in_reset = phases_in_reset;
    item.outlasts_training_start = outlasts_training_start;
    give(item);
    item.wait_finished();
  endtask
endclass
