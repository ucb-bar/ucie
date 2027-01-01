// The remote requests an exit while the link trains, and the training takes
// longer than the 8 ms of the remote. The remote then takes the link to
// LinkError, before or after our answer. Both layers have to follow and train
// again
class adapter_long_training_sequence extends adapter_open_request_sequence;
  typedef enum int {MomentGivesUpInTraining, MomentGivesUpAfterAnswer} moment_e;

  localparam int unsigned ROUNDS_EACH = 2;

  // In percent of the timeout of the remote. A timeout is "minus 0% and plus
  // 50%"
  localparam int unsigned TRAINING_LEAST_PERCENT = 102;
  localparam int unsigned TRAINING_MOST_PERCENT = 150;

  localparam int unsigned START_CLOCKS_MOST = 50;
  localparam int unsigned REACTION_CLOCKS_MOST = 30;

  // 8 ms of the remote, set by the test
  realtime remote_timeout;

  `uvm_object_utils(adapter_long_training_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    moment_e moments[$];
    if (remote_timeout == 0) `uvm_fatal("stimulus", "no time for the remote")
    repeat (ROUNDS_EACH) moments = {moments, MomentGivesUpInTraining,
                                    MomentGivesUpAfterAnswer};
    moments.shuffle();

    // Next training begins only once RDI is in Reset
    p_sequencer.rdi_sequencer.cfg.early_training_percent = 0;
    foreach (moments[i]) begin
      play(moments[i], SidebandMsgLinkMgmtAdapter0ReqLinkReset,
           SidebandMsgLinkMgmtAdapter0RspLinkReset, "link_reset");
      play(moments[i], SidebandMsgLinkMgmtAdapter0ReqDisable,
           SidebandMsgLinkMgmtAdapter0RspDisable, "disable");
    end
    settle();
  endtask

  local task play(moment_e moment, sideband_msg_e request,
                  sideband_msg_e response, string name);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    string scene = {name, "_", moment.name()};
    situation_log::expect_one(scene);
    settle();
    phy.holds_training = 1;
    ask_in_training(request);
    #(remote_timeout * $urandom_range(TRAINING_MOST_PERCENT,
                                      TRAINING_LEAST_PERCENT) / 100);
    if (moment == MomentGivesUpAfterAnswer) begin
      phy.holds_training = 0;
      wait_for_message(SidebandDirectionToRemote, response);
      wait_clocks($urandom_range(REACTION_CLOCKS_MOST));
    end
    enter_linkerror();
    phy.holds_training = 0;
    situation_log::note(scene);
  endtask

  local task ask_in_training(sideband_msg_e request);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    command_phy(StatusLinkReset);
    ask_above(RequestActive);
    rdi.wait_for_status(StatusReset);
    rdi.wait_for_training();
    wait_clocks($urandom_range(START_CLOCKS_MOST));
    listen_anew();
    ask_remote(request, 0);
  endtask

  local task enter_linkerror();
    command_phy(StatusLinkError);
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusLinkError);
    p_sequencer.fdi_sequencer.link.wait_for_status(StatusLinkError);
  endtask
endclass
