// Common steps for sequences that control both sides
virtual class protocol_base_sequence extends uvm_sequence;
  `uvm_declare_p_sequencer(protocol_virtual_sequencer)

  function new(string name = "");
    super.new(name);
  endfunction

  protected task set_request(user_request_e request, bit level,
                             int unsigned clocks = 0);
    protocol_user_request_sequence change =
        protocol_user_request_sequence::type_id::create("change");
    if (!change.randomize() with {request == local::request;
                                  level == local::level;
                                  clocks == local::clocks;})
      `uvm_fatal("randomize", "request")
    change.start(p_sequencer.protocol_user_sequencer, this);
  endtask

  protected task set_enables(report_enables_s enables);
    protocol_user_enable_sequence change =
        protocol_user_enable_sequence::type_id::create("change");
    change.enables = enables;
    change.start(p_sequencer.protocol_user_sequencer, this);
  endtask

  protected task clear_requests();
    for (int unsigned i = UserRequestRetrain; i < REQUESTS; i++)
      set_request(user_request_e'(i), 0);
  endtask

  protected task send_words(int unsigned words);
    protocol_user_word_sequence burst =
        protocol_user_word_sequence::type_id::create("burst");
    burst.words = words;
    burst.start(p_sequencer.protocol_user_sequencer, this);
  endtask

  protected task send_adapter_words(int unsigned words);
    layer_data_sequence burst = layer_data_sequence::type_id::create("burst");
    burst.flits = words;
    burst.start(p_sequencer.fdi_sequencer, this);
  endtask

  protected task exchange_words(int unsigned down, int unsigned up);
    fork
      send_words(down);
      send_adapter_words(up);
    join
  endtask

  protected task stall();
    layer_stall_sequence pause = layer_stall_sequence::type_id::create("pause");
    pause.start(p_sequencer.fdi_sequencer, this);
  endtask

  // User keeps its request during the stall
  protected task hold_stall(int unsigned clocks);
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    adapter.holds_stall = 1;
    fork
      stall();
      begin
        #(clocks * 1ns);
        adapter.holds_stall = 0;
      end
    join
  endtask

  protected task command_adapter(state_status_e target);
    layer_command_sequence command =
        layer_command_sequence::type_id::create("command");
    command.target = target;
    command.start(p_sequencer.fdi_sequencer, this);
  endtask

  protected task give(layer_seq_item item, bit waits = 1);
    start_item(item, -1, p_sequencer.fdi_sequencer);
    finish_item(item);
    if (waits) item.wait_finished();
  endtask

  protected function layer_seq_item make_item(layer_operation_e operation);
    layer_seq_item item = layer_seq_item::type_id::create("item");
    if (!item.randomize() with {this.operation == local::operation;
                                data.size() == 0;})
      `uvm_fatal("randomize", operation.name())
    return item;
  endfunction

  protected task give_word(bit is_bad);
    layer_seq_item word = layer_seq_item::type_id::create("word");
    int unsigned bytes = p_sequencer.fdi_sequencer.cfg.flit_bytes();
    if (!word.randomize() with {operation == LayerOperationSendData; data.size() == bytes;})
      `uvm_fatal("randomize", "word")
    word.has_error = is_bad;
    give(word, 0);
  endtask

  protected task report_error(layer_reported_error_e error);
    layer_seq_item item = make_item(LayerOperationReportError);
    item.reported_error = error;
    give(item);
  endtask

  // State that is never reached is a separate error. The rest of the test
  // depends on the state, so the run ends here.
  protected task wait_for_status(state_status_e status);
    bit is_there;
    fork
      begin
        fork
          begin
            p_sequencer.fdi_sequencer.link.wait_for_status(status);
            is_there = 1;
          end
          #(p_sequencer.cfg.longest_way());
        join_any
        disable fork;
      end
    join
    if (!is_there)
      `uvm_fatal("no_state", $sformatf("expected %s, actual %s for %0t",
                                       status.name(),
                                       status_name(
                                           p_sequencer.fdi_sequencer.link.status),
                                       p_sequencer.cfg.longest_way()))
  endtask

  // Returns to Active with words in both directions from any state. The Adapter
  // may still plan to leave Active, so several attempts may be needed.
  protected task settle();
    clear_requests();
    p_sequencer.permission.shows_presence = 1;
    set_request(UserRequestActive, 1);
    do begin
      wait_for_status(StatusActive);
      #(p_sequencer.cfg.patience());
    end while (p_sequencer.fdi_sequencer.link.status != StatusActive);
    exchange_words($urandom_range(20, 1), $urandom_range(20, 1));
    #(2 * p_sequencer.cfg.patience());
  endtask
endclass
