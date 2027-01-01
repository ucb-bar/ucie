// FDI stays in the exit state of the last link, the next link trains with RDI
// still in Reset, and the Protocol Layer has no request. The remote requests an
// exit. FDI has to follow it as well, even if the training then fails and no
// remote is left to answer
class adapter_resting_exit_sequence extends adapter_open_request_sequence;
  typedef enum int {LinkEndStaysUp, LinkEndTrainingFails} link_end_e;

  // PHY gives up only half of the trainings that are to fail
  localparam int unsigned ROUNDS_UP = 3;
  localparam int unsigned ROUNDS_FAILING = 8;
  localparam int unsigned STEP_MOST = 10;
  localparam int unsigned STAY_CLOCKS = 40;

  // Clocks after which FDI must have followed
  localparam int unsigned REST_CLOCKS = 300;

  local int unsigned usual_training;
  local int unsigned usual_end;
  local int unsigned usual_loss;

  `uvm_object_utils(adapter_resting_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    link_end_e rows[$];
    usual_training = phy.early_training_percent;
    usual_end = phy.ends_itself_percent;
    usual_loss = phy.presence_lost_in_reset_percent;
    repeat (ROUNDS_UP) rows.push_back(LinkEndStaysUp);
    repeat (ROUNDS_FAILING) rows.push_back(LinkEndTrainingFails);
    rows.shuffle();
    situation_log::expect_one("disabled_requested_of_resting_fdi");
    situation_log::expect_one("training_failed_behind_request");
    foreach (rows[i]) begin
      settle();
      ask_resting(rows[i]);
    end
    settle();
  endtask

  local task ask_resting(link_end_e link_end);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    bit was_asked;

    // Remote starts the next link, which this side hasn't requested
    phy.early_training_percent = 100;
    phy.ends_itself_percent = 100;
    if (link_end == LinkEndTrainingFails) phy.presence_lost_in_reset_percent = 100;
    slow_phy(STAY_CLOCKS);
    ask_above(RequestLinkReset);
    fdi.wait_for_status(StatusLinkReset);
    wait (is_link_down(rdi.status));
    wait (rdi.status == StatusReset && rdi.is_present || is_up(rdi.status));
    hurry_phy();
    listen_anew();
    wait_clocks($urandom_range(STEP_MOST));
    if (rdi.status == StatusReset && rdi.is_present)
      ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
    repeat (REST_CLOCKS) begin
      wait_clocks(1);
      if (was_heard(SidebandDirectionFromRemote, SidebandMsgLinkMgmtAdapter0ReqDisable)) begin
        was_asked = rdi.status == StatusReset && rdi.is_present;
        if (was_asked && fdi.status == StatusLinkReset &&
            fdi.request != RequestActive)
          situation_log::note("disabled_requested_of_resting_fdi");
      end
      if (was_asked && link_end == LinkEndTrainingFails &&
          rdi.status == StatusReset && !rdi.is_present) begin
        situation_log::note("training_failed_behind_request");
        was_asked = 0;
      end
    end
    phy.early_training_percent = usual_training;
    phy.ends_itself_percent = usual_end;
    phy.presence_lost_in_reset_percent = usual_loss;
  endtask
endclass
