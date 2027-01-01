// Creates situations that need several events in a fixed order, each in every
// run. If a random value of the Adapter prevents a situation, it is repeated.
class protocol_rare_scene_sequence extends protocol_base_sequence;
  localparam int unsigned TRIES_MOST = 40;

  localparam int unsigned TRAINING_LEAST = 4;
  localparam int unsigned TRAINING_MOST = 12;

  // Next training starts in LinkReset, which has to last this long
  localparam int unsigned LINKRESET_LEAST = 20;
  localparam int unsigned LINKRESET_MOST = 30;

  localparam int unsigned READY_LATE_MOST = 7;

  // Long enough for all earlier activity to end
  localparam int unsigned QUIET_CLOCKS = 40;

  // Stall is only acknowledged quickly with a fast transmit clock, which
  // the test provides
  bit stalls_only;

  `uvm_object_utils(protocol_rare_scene_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    protocol_scene_e scenes[$];
    protocol_scene_e scene = scene.first();
    repeat (scene.num()) begin
      if (scene != ProtocolSceneStallAnsweredEarly) scenes.push_back(scene);
      scene = scene.next();
    end
    scenes.shuffle();
    if (stalls_only) scenes = '{ProtocolSceneStallAnsweredEarly};
    set_enables('1);
    settle();
    foreach (scenes[i]) begin
      bring_about(scenes[i]);
      settle();
    end
  endtask

  local task bring_about(protocol_scene_e scene);
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    layer_config usual;
    if (!$cast(usual, adapter.clone())) `uvm_fatal("clone", "adapter")
    `uvm_info("scene", scene.name(), UVM_LOW)
    for (int unsigned i = 0; i < TRIES_MOST; i++) begin
      if (p_sequencer.scenes.has_seen(scene)) break;
      case (scene)
        ProtocolSceneReceiverOpenFirst:     open_receiver_first(1);
        ProtocolSceneReceiverOpenWithNothingRequested:
          open_receiver_first(0);
        ProtocolSceneTrainingEndsFirst: end_training_first();
        ProtocolSceneActiveDespiteRetrainRequest: hold_retrain_request();
        ProtocolSceneBadWordInReset:    send_bad_word_from(StatusLinkReset);
        ProtocolSceneBadWordInRetrain:  send_bad_word_from(StatusRetrain);
        ProtocolSceneNewWordInStall:    offer_new_word_in_stall();
        ProtocolSceneWordTakenIntoLinkError:
          take_word_into_linkerror(i % (READY_LATE_MOST + 1));
        ProtocolSceneStallAnsweredEarly: stall();
        default:                         ;
      endcase
      adapter.copy(usual);
    end
    if (!p_sequencer.scenes.has_seen(scene))
      `uvm_error("scene_missed", $sformatf(
          "expected %s, actual none in %0d tries", scene.name(), TRIES_MOST))
  endtask

  // The layer requests Active without a request of the user once the link is
  // present. The user therefore requests LinkReset again by then, and the
  // Adapter hasn't responded yet when it opens the receiver for the remote.
  local task open_receiver_first(bit user_asks);
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    adapter.linkreset_ends_itself_percent = 100;
    adapter.early_training_percent = 100;
    adapter.keeps_first_request_percent = 0;
    adapter.training_delay.set_range(TRAINING_LEAST, TRAINING_MOST);
    adapter.transition_delay.set_range(LINKRESET_LEAST, LINKRESET_MOST);
    set_request(UserRequestActive, 0);
    set_request(UserRequestLinkReset, 1);
    wait_for_status(StatusLinkReset);
    p_sequencer.permission.set_entry(StatusLinkReset, 0);
    wait_for_status(StatusReset);
    #(p_sequencer.cfg.patience());
    set_request(UserRequestLinkReset, 0);
    if (user_asks) set_request(UserRequestActive, 1);
    wait_for_status(StatusActive);
    set_request(UserRequestActive, 1);
    p_sequencer.permission.set_entry(StatusLinkReset, 1);
  endtask

  // Training that fails immediately, as its level may fall without a clock
  // acknowledge. The next training starts only after that.
  local task end_training_first();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    adapter.early_training_percent = 0;
    adapter.holds_start = 1;
    command_adapter(StatusLinkReset);
    wait_for_status(StatusReset);
    p_sequencer.cfg.trainings_to_fail = 1;
    #(p_sequencer.cfg.patience());
    p_sequencer.cfg.trainings_to_fail = 0;
    adapter.holds_start = 0;
    wait_for_status(StatusActive);
  endtask

  // Adapter ignores Retrain in Reset, so the link has to come up although
  // the user never requests Active. The remote starts the training in this
  // case.
  local task hold_retrain_request();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    adapter.linkreset_ends_itself_percent = 100;
    adapter.early_training_percent = 0;
    adapter.remote_starts_training = 1;
    command_adapter(StatusLinkReset);
    wait_for_status(StatusLinkReset);
    set_request(UserRequestActive, 0);
    set_request(UserRequestRetrain, 1);
    wait_for_status(StatusReset);
    wait_for_status(StatusActive);
    set_request(UserRequestRetrain, 0);
  endtask

  // Remote may be in Active first, and its words arrive as soon as the
  // receiver is open
  local task send_bad_word_from(state_status_e status);
    p_sequencer.fdi_sequencer.cfg.valid_percent = 100;
    p_sequencer.permission.set_entry(StatusActive, 0);
    command_adapter(status);
    wait_for_status(status == StatusLinkReset ? StatusReset : status);
    give_word(1);
    #(p_sequencer.cfg.patience());
    p_sequencer.permission.set_entry(StatusActive, 1);
    wait_for_status(StatusActive);
  endtask

  // Word waits until LinkError and may be accepted there as long as the
  // stall is not acknowledged. The Adapter needs at least one clock to enter
  // LinkError, so each distance is tried.
  local task take_word_into_linkerror(int unsigned ready_late);
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    adapter.ready_percent = 0;
    adapter.transition_delay.set_range(0, 0);
    fork
      send_words(1);
      begin
        #(QUIET_CLOCKS * p_sequencer.cfg.transmit_period);
        fork
          stall();
          begin
            #(QUIET_CLOCKS * p_sequencer.cfg.clock_period);
            fork
              command_adapter(StatusLinkError);
              begin
                #(ready_late * p_sequencer.cfg.clock_period);
                adapter.ready_percent = 100;
              end
            join
          end
        join
      end
    join
    settle();
  endtask

  // Waiting word is withdrawn in LinkError. The user has no word until the
  // stall of the next Active, so no other event indicates to the layer that the
  // old word was withdrawn.
  local task offer_new_word_in_stall();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    protocol_user_config user = p_sequencer.cfg.m_protocol_user_agent_cfg;
    realtime until_shown = QUIET_CLOCKS * p_sequencer.cfg.transmit_period;
    int unsigned usual_percent = user.flush_percent;
    int unsigned usual_ready = adapter.ready_percent;
    random_delay usual_gap;
    if (!$cast(usual_gap, user.gap_delay.clone())) `uvm_fatal("clone", "gap")
    user.flush_percent = 100;
    user.gap_delay.set_range(0, 0);

    // Word from before the gap is sent first
    send_words(1);
    adapter.ready_percent = 0;
    fork
      send_words(1);
      begin
        #until_shown;
        command_adapter(StatusLinkError);
        wait_for_status(StatusLinkError);
        wait_for_status(StatusActive);

        // If the clock was stopped the whole time, the word is still offered
        // and has to be sent before the next attempt
        adapter.ready_percent = usual_ready;
      end
    join
    #until_shown;
    adapter.holds_stall = 1;
    fork
      stall();
      begin
        wait (p_sequencer.fdi_sequencer.link.is_leaving ||
              p_sequencer.fdi_sequencer.link.status != StatusActive);
        fork
          send_words(1);
          begin
            #until_shown;
            adapter.holds_stall = 0;
          end
        join
      end
    join
    user.flush_percent = usual_percent;
    user.gap_delay.copy(usual_gap);
  endtask
endclass
