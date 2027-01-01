// Base class of the sequences for the whole environment, with their common
// steps
virtual class adapter_base_sequence extends uvm_sequence;
  `uvm_declare_p_sequencer(adapter_virtual_sequencer)

  // Long enough for everything in flight to arrive
  localparam time QUIET_TIME = 10us;

  // Set by the test where a sequence counts clocks or resets the block
  virtual clock_reset_if clock_reset_vif;

  // Set by a test that has to show its scenes in every run. A seed that reaches
  // a scene by chance only does so until the next change of the testbench
  bit shows_scenes;

  // Scene that occurs in one of eight rounds is then missed once in half a
  // million runs
  localparam int unsigned EXTRA_ROUNDS_MOST = 100;
  localparam int unsigned WIDEST_SIDEBAND = 32;

  function new(string name = "");
    super.new(name);
  endfunction

  // Fewer for a sequence with long rounds, as SCENE_MISSING has to be reported
  // before the time limit of the test
  protected virtual function int unsigned extra_rounds_most();
    return EXTRA_ROUNDS_MOST;
  endfunction

  // Runs more rounds after the usual ones until the scene has occurred
  protected task finish_scene(string scene);
    int unsigned extra = 0;
    if (!shows_scenes) return;
    while (situation_log::times(scene) == 0 &&
           extra < extra_rounds_most()) begin
      play_round(scene);
      extra++;
    end
    if (situation_log::times(scene) == 0)
      `uvm_error("scene_missing", $sformatf(
          "expected %s, which didn't occur in %0d extra rounds", scene, extra))
    else if (extra != 0)
      `uvm_info("scene", $sformatf("%s took %0d extra rounds", scene, extra),
                UVM_LOW)
  endtask

  // One more round of a sequence that shows this scene
  protected virtual task play_round(string scene);
  endtask

  protected task wait_clocks(int unsigned clocks);
    repeat (clocks) @(posedge clock_reset_vif.clock);
  endtask

  // Packets take longer on a sideband narrower than this one
  protected function int unsigned scale_to_sideband(int unsigned clocks);
    return clocks * WIDEST_SIDEBAND /
           p_sequencer.rdi_sequencer.cfg.config_width;
  endfunction

  protected task reset_link(int unsigned clocks);
    adapter_register_item item = adapter_register_item::type_id::create("item");
    start_item(item, -1, p_sequencer.register_sequencer);
    item.operation = AdapterRegisterOperationLinkReset;
    item.clocks = clocks;
    finish_item(item);
  endtask

  protected task send_good_access();
    mailbox_access access = mailbox_access::type_id::create("access");
    start_item(access, -1, p_sequencer.mailbox_sequencer);
    if (!access.randomize() with {flaw == MailboxFlawNone; gap == 0;})
      `uvm_fatal("randomize", "mailbox access")
    finish_item(access);
  endtask

  protected task request_state(state_request_e goal,
                               output state_status_e reached);
    fdi_state_sequence change = fdi_state_sequence::type_id::create("change");
    change.goal = goal;
    change.start(p_sequencer.fdi_sequencer, this);
    reached = change.final_status;
  endtask

  // Link may go down once more for an earlier reason, and the Protocol
  // Layer brings it up again without a request
  protected task settle();
    state_status_e reached;
    do begin
      request_state(RequestActive, reached);
      #QUIET_TIME;
    end while (p_sequencer.fdi_sequencer.link.status != StatusActive);
    exchange_words();
    #QUIET_TIME;
  endtask

  // Sends words in both directions at once, and every one of them has to arrive
  protected task exchange_words();
    fork
      send_burst(p_sequencer.fdi_sequencer);
      send_burst(p_sequencer.rdi_sequencer);
    join
  endtask

  protected task send_burst(layer_sequencer sequencer);
    layer_data_sequence burst = layer_data_sequence::type_id::create("burst");
    if (!burst.randomize()) `uvm_fatal("randomize", "burst")
    burst.start(sequencer, this);
  endtask

  // For behavior that only shows while a link comes up. Before the first reset
  // there is no state yet, and no link to take down
  protected task take_link_down();
    if (!layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status) &&
        p_sequencer.rdi_sequencer.link.status !== StatusRetrain) return;
    command_phy(StatusLinkError);
    wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
  endtask

  protected task command_phy(state_status_e target, bit passes_active = 0);
    layer_command_sequence command =
        layer_command_sequence::type_id::create("command");
    command.target = target;
    command.passes_active = passes_active;
    command.start(p_sequencer.rdi_sequencer, this);
  endtask

  // PHY withholds the credits of the bus until the Adapter has only `left`
  // credits. A refusal of the parity feature costs one, and one more if the
  // Adapter stalls first. So with none left over the last answer may never
  // leave, and with some left over one credit too many may be used. In that
  // case the task starts again
  protected task spend_credits(int unsigned left = 0);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status link = p_sequencer.rdi_sequencer.link;
    int unsigned goal = phy.lower_config_credits > left
                        ? phy.lower_config_credits - left : 0;
    phy.withholds_credits = 1;
    while (link.credits_owed != goal) begin
      bit is_answered = 0;
      if (link.credits_owed > goal) begin
        phy.withholds_credits = 0;
        wait (link.credits_owed <= goal);
        phy.withholds_credits = 1;
        continue;
      end
      fork
        begin
          ask_remote(SidebandMsgParityFeatureReq);
          is_answered = 1;
        end
      join_none

      // Written as one expression, as a wait doesn't react to variables that a
      // function reads
      wait (is_answered || left == 0 && link.credits_owed >= goal);
    end
  endtask

  protected function void let_go();
    p_sequencer.rdi_sequencer.cfg.withholds_credits = 0;
    p_sequencer.rdi_sequencer.cfg.withholds_wake = 0;
  endfunction

  protected task ask_remote(sideband_msg_e message,
                            bit waits_for_response = 1);
    sideband_message_sequence question =
        sideband_message_sequence::type_id::create("question");
    question.message = message;
    question.waits_for_response = waits_for_response;
    question.start(p_sequencer.remote_sequencer, this);
  endtask

  protected task raise_link_error();
    layer_link_error_sequence failure =
        layer_link_error_sequence::type_id::create("failure");
    failure.start(p_sequencer.fdi_sequencer, this);
  endtask

  protected task act_as_software(adapter_register_operation_e operation);
    adapter_register_item item = adapter_register_item::type_id::create("item");
    start_item(item, -1, p_sequencer.register_sequencer);
    if (!item.randomize() with {operation == local::operation;})
      `uvm_fatal("randomize", "register item")
    finish_item(item);
  endtask
endclass
