// Two stalls follow each other as closely as the Protocol Layer allows. It
// withdraws a request for Retrain just before the PHY leaves Active, or
// requests Active while the stall of the exit is still open
class adapter_close_stalls_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 40;
  localparam int unsigned SECOND_THOUGHT_CLOCKS = 200;
  localparam int unsigned NEXT_STALL_CLOCKS = 60;
  localparam int unsigned SAME_MOMENT_CLOCKS = 8;
  localparam int unsigned REST_CLOCKS = 200;
  localparam int unsigned ALWAYS = 100;

  // Clocks that the Protocol Layer takes to answer a stall
  localparam int unsigned USUAL_ANSWER = 10;
  localparam int unsigned SLOW_ANSWER_LEAST = 40;
  localparam int unsigned SLOW_ANSWER_MOST = 120;

  // Time that the PHY stays in a state
  localparam int unsigned SHORT_STAY = 4;
  localparam int unsigned USUAL_STAY = 40;
  localparam int unsigned LONG_STAY = 400;

  // Set by a test for the words that the old link leaves behind
  bit only_passes_active;

  // FDI follows before RDI is in Active again, and not after it
  bit answers_soon;

  `uvm_object_utils(adapter_close_stalls_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) play_round("");
    finish_scene("old_word_beside_next_link");
    wait fork;
    settle();
  endtask

  protected virtual task play_round(string scene);
    choose_habits();
    if (only_passes_active || $urandom_range(1)) start_words();
    #($urandom_range(REST_CLOCKS) * 1ns);
    if (only_passes_active) pass_through_active();
    else begin
      randcase
        2: take_retrain_back();
        2: swap_stalls();
        2: leave_through_retrain();
        2: leave_with_phy();
        2: go_down_and_up();
        2: leave_on_both_sides();
        3: pass_through_active();
        2: go_below_old_link();
      endcase
    end
    #($urandom_range(REST_CLOCKS) * 1ns);
    ask_for(RequestActive);
  endtask

  local function void choose_habits();
    layer_config protocol = p_sequencer.fdi_sequencer.cfg;
    randcase
      1: protocol.acknowledge_delay.set_range(0, 0);
      1: protocol.acknowledge_delay.set_range(0, USUAL_ANSWER);
      2: protocol.acknowledge_delay.set_range(0, SLOW_ANSWER_MOST);
      2: protocol.acknowledge_delay.set_range(SLOW_ANSWER_LEAST,
                                              SLOW_ANSWER_MOST);
    endcase
    protocol.request_delay.set_range(0, $urandom_range(1) ? 0 : SHORT_STAY);
    choose_stay();
  endfunction

  local function void choose_stay();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    randcase
      1: phy.transition_delay.set_range(0, 0);
      2: phy.transition_delay.set_range(0, SHORT_STAY);
      1: phy.transition_delay.set_range(0, USUAL_STAY);
    endcase
  endfunction

  local task start_words();
    fork
      exchange_words();
    join_none
  endtask

  // Adapter may have stalled for the request by then, and releases the
  // stall again. The PHY is too slow to follow the request, and then fast with
  // a stall of its own
  local task take_retrain_back();
    p_sequencer.rdi_sequencer.cfg.transition_delay.set_range(SECOND_THOUGHT_CLOCKS,
                                                   LONG_STAY);
    start_words();
    fork
      ask_for(RequestRetrain);
    join_none
    #($urandom_range(SECOND_THOUGHT_CLOCKS) * 1ns);
    ask_for(RequestActive, 1);
    choose_stay();
    #($urandom_range(NEXT_STALL_CLOCKS) * 1ns);
    leave_with_phy();
  endtask

  // The PHY stalls in the same clocks in which the stall of FDI is released
  local task swap_stalls();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    p_sequencer.fdi_sequencer.cfg.request_delay.set_range(0, 0);
    phy.transition_delay.set_range(SECOND_THOUGHT_CLOCKS, LONG_STAY);
    start_words();
    fork
      ask_for(RequestRetrain);
    join_none
    wait_for_answer();
    phy.transition_delay.set_range(0, 0);
    fork
      ask_for(RequestActive, 1);
    join_none
    #($urandom_range(SAME_MOMENT_CLOCKS) * 1ns);
    leave_with_phy();
  endtask

  // RDI passes through Retrain, LinkReset and Reset before FDI has left Active,
  // and the Protocol Layer offers words all the time
  local task leave_through_retrain();
    int unsigned longest = $urandom_range(USUAL_STAY);
    p_sequencer.rdi_sequencer.cfg.transition_delay.set_range(0, longest);
    if ($urandom_range(1))
      p_sequencer.fdi_sequencer.cfg.acknowledge_delay.set_range(0, SHORT_STAY);
    start_words();
    if (p_sequencer.rdi_sequencer.link.status !== StatusActive) return;
    command_phy(StatusRetrain);

    // Second command would replace one that is still waiting
    wait (p_sequencer.rdi_sequencer.link.status !== StatusActive);
    command_phy(StatusLinkReset);
  endtask

  // Waits until the Protocol Layer has just stopped
  local task wait_for_answer();

    // In a separate process, as `disable fork` stops all children of the
    // process
    fork begin
      fork
        wait (p_sequencer.fdi_sequencer.link.is_leaving);
        #(SLOW_ANSWER_MOST * 1ns);
      join_any
      disable fork;
    end join
  endtask

  // LinkReset lasts as long as the PHY stays in it, as Active is still
  // requested on RDI
  local task leave_with_phy();
    if (p_sequencer.rdi_sequencer.link.status !== StatusActive) return;
    randcase
      2: begin
        layer_stall_sequence stall =
            layer_stall_sequence::type_id::create("stall");
        stall.start(p_sequencer.rdi_sequencer, this);
      end
      2: command_phy(StatusRetrain);
      4: command_phy(StatusLinkReset);
      1: command_phy(StatusDisabled);
    endcase
  endtask

  // Active is requested in the first clock of the lower state
  local task go_down_and_up();
    ask_for($urandom_range(1) ? RequestLinkReset : RequestDisabled);
  endtask

  // FDI stalls for its own exit while RDI, whose stall has ended, goes down
  local task leave_on_both_sides();
    p_sequencer.fdi_sequencer.cfg.acknowledge_delay.set_range(0, USUAL_ANSWER);
    leave_with_phy();
    #($urandom_range(NEXT_STALL_CLOCKS) * 1ns);
    go_down_and_up();
  endtask

  // Remote ends the link with LinkReset, and the Protocol Layer requests
  // Disabled before FDI has followed. FDI stays there, and no message can
  // inform the remote
  local task go_below_old_link();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned usual_end = phy.linkreset_ends_itself_percent;
    if (p_sequencer.rdi_sequencer.link.status !== StatusActive) return;
    phy.linkreset_ends_itself_percent = ALWAYS;
    command_phy(StatusLinkReset);
    wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
    #($urandom_range(NEXT_STALL_CLOCKS) * 1ns);
    ask_for(RequestDisabled);
    phy.linkreset_ends_itself_percent = usual_end;
    #($urandom_range(LONG_STAY, REST_CLOCKS) * 1ns);
  endtask

  // Stall of RDI ends before the state changes, so FDI needs a second one.
  // The next link trains, and the remote ends it before the Protocol Layer has
  // answered that stall. RDI is in Active in between, although this side hasn't
  // requested it
  local task pass_through_active();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned usual_training = phy.early_training_percent;
    int unsigned usual_end = phy.linkreset_ends_itself_percent;
    int unsigned usual_release = phy.early_release_percent;
    int unsigned training_least = phy.training_delay.minimum;
    int unsigned training_most = phy.training_delay.maximum;
    phy.transition_delay.set_range(0, $urandom_range(1) ? 0 : SHORT_STAY);
    phy.training_delay.set_range(0, SHORT_STAY);
    phy.early_training_percent = ALWAYS;
    phy.linkreset_ends_itself_percent = ALWAYS;
    phy.early_release_percent = ALWAYS;
    if (answers_soon) begin
      p_sequencer.fdi_sequencer.cfg.acknowledge_delay.set_range(0, 0);
      p_sequencer.fdi_sequencer.cfg.request_delay.set_range(SLOW_ANSWER_LEAST,
                                                       SLOW_ANSWER_MOST);
    end else
      p_sequencer.fdi_sequencer.cfg.acknowledge_delay.set_range(SLOW_ANSWER_LEAST,
                                                           SLOW_ANSWER_MOST);
    start_words();
    if ($urandom_range(1) && p_sequencer.rdi_sequencer.link.status === StatusActive)
    begin
      command_phy(StatusRetrain);
      wait (p_sequencer.rdi_sequencer.link.status !== StatusActive);
    end
    command_phy(StatusLinkReset);

    // In LinkReset the command would lead directly to Disabled
    wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
    if (answers_soon) begin
      command_phy(StatusReset);
      wait (p_sequencer.rdi_sequencer.link.status === StatusReset);
    end else wait_for_phy(StatusReset);
    command_phy($urandom_range(1) ? StatusLinkReset : StatusDisabled, 1);
    wait_for_phy(StatusActive);
    phy.transition_delay.set_range(0, USUAL_STAY);
    #($urandom_range(REST_CLOCKS) * 1ns);
    phy.training_delay.set_range(training_least, training_most);
    phy.early_training_percent = usual_training;
    phy.linkreset_ends_itself_percent = usual_end;
    phy.early_release_percent = usual_release;
  endtask

  // Link may stay down instead if the PHY hadn't begun to train
  local task wait_for_phy(state_status_e status);
    fork begin
      fork
        wait (p_sequencer.rdi_sequencer.link.status === status);
        #(USUAL_STAY * 1ns);
      join_any
      disable fork;
    end join
  endtask

  local task ask_for(state_request_e goal, bit takes_back = 0);
    fdi_state_sequence change = fdi_state_sequence::type_id::create("change");
    change.goal = goal;
    change.takes_back = takes_back;
    change.start(p_sequencer.fdi_sequencer, this);
  endtask
endclass
