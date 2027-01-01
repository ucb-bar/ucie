// PHY trains again while RDI is still in LinkReset or Disabled, and FDI
// follows the end of the old link only after that. On the new link the remote
// requests the same state. FDI has to enter it once more, as "Remote Link
// partner requests entry" applies to the link on which the request arrived
class adapter_early_training_sequence extends adapter_open_request_sequence;
  typedef enum int {
    // New training ends without a link
    MomentLinkResetAfterEarlyTraining,
    MomentDisableAfterEarlyTraining,

    // New link is up, and RDI leaves it for LinkReset at once
    MomentDisableOnEarlyLink
  } moment_e;

  localparam int unsigned ROUNDS_EACH = 4;
  localparam int unsigned BEHIND_MOST = 12;
  localparam int unsigned REST_CLOCKS = 60;

  // Clocks for a request to arrive
  localparam int unsigned CARRY_CLOCKS = 200;

  local bit is_early;
  local bit is_same_link;

  `uvm_object_utils(adapter_early_training_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned percent = phy.early_training_percent;
    moment_e rows[$];
    moment_e row = row.first();
    repeat (row.num()) begin
      repeat (ROUNDS_EACH) rows.push_back(row);
      situation_log::expect_one(row.name());
      row = row.next();
    end
    rows.shuffle();
    foreach (rows[i]) begin
      settle();
      `uvm_info("early_training", rows[i].name(), UVM_LOW)
      phy.early_training_percent = 100;
      follow_behind_training(rows[i]);
      if (rows[i] == MomentDisableOnEarlyLink) ask_with_link(rows[i]);
      else ask_in_training(rows[i]);
      phy.early_training_percent = percent;
      wait fork;
    end
    settle();
  endtask

  // Protocol Layer keeps its receiver open, and FDI can't leave before the
  // receiver is closed
  local task follow_behind_training(moment_e moment);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_config protocol = p_sequencer.fdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    state_status_e target = moment == MomentLinkResetAfterEarlyTraining
                                ? StatusLinkReset : StatusDisabled;
    phy.holds_training = 1;
    phy.fails_training = moment != MomentDisableOnEarlyLink;
    protocol.keeps_receiver_open = 1;
    command_phy(target);
    rdi.wait_for_status(target);
    wait (!rdi.is_present && !rdi.is_training);
    wait (rdi.is_training);
    is_early = is_up(fdi.status) && rdi.status == target;
    wait_clocks($urandom_range(BEHIND_MOST, 1));
    protocol.keeps_receiver_open = 0;
    fdi.wait_for_status(target);
    is_same_link = 1;
    fork
      begin
        wait (!rdi.is_training && !rdi.is_present);
        is_same_link = 0;
      end
    join_none
    ask_above(RequestActive);
    wait (rdi.status != target && fdi.status != target);
    listen_anew();
    wait_clocks($urandom_range(REST_CLOCKS));
  endtask

  local task ask_in_training(moment_e moment);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    ask_and_note(moment, moment == MomentLinkResetAfterEarlyTraining
                             ? SidebandMsgLinkMgmtAdapter0ReqLinkReset
                             : SidebandMsgLinkMgmtAdapter0ReqDisable);
    phy.holds_start = 1;
    phy.holds_training = 0;
    rdi.wait_for_training_end();
    phy.fails_training = 0;
    wait_clocks(CARRY_CLOCKS);
    phy.holds_start = 0;
  endtask

  local task ask_with_link(moment_e moment);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    p_sequencer.rdi_sequencer.cfg.holds_training = 0;
    wait (is_up(rdi.status));
    wait_clocks($urandom_range(REST_CLOCKS));
    ask_and_note(moment, SidebandMsgLinkMgmtAdapter0ReqDisable);
    command_phy(StatusLinkReset);
  endtask

  // Request arrives on the link whose training began before FDI was down
  local task ask_and_note(moment_e moment, sideband_msg_e request);
    bit has_come = 0;
    ask_remote(request, 0);
    repeat (CARRY_CLOCKS) begin
      has_come = was_heard(SidebandDirectionFromRemote, request);
      if (has_come) break;
      wait_clocks(1);
    end
    if (has_come && is_early && is_same_link)
      situation_log::note(moment.name());
  endtask
endclass
