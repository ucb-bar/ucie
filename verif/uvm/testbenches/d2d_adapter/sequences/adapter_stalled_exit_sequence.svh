// The remote requests an exit, and the PHY has a stall of its own at about the
// time of our answer. RDI stays in Active after it and leaves later. A stall
// gives no information about the remote, whether it began before or after our
// answer left, and FDI has to stay open for the last words
class adapter_stalled_exit_sequence extends adapter_stalled_answer_sequence;
  // Clocks for which RDI stays in Active, so that the stalls end there
  localparam int unsigned HOLD_CLOCKS = 400;

  // Between two stalls
  localparam int unsigned REST_LEAST = 10;
  localparam int unsigned REST_MOST = 40;

  localparam int unsigned STALL_MOST = 10;

  // Another stall follows the one that coincides with the answer
  local bit has_second_stall;

  `uvm_object_utils(adapter_stalled_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("exit_waits_past_early_stall");
    situation_log::expect_one("exit_waits_past_late_stall");
    situation_log::expect_one("exit_stalled_on_both_sides_of_answer");
    if (keeps_step && clock_reset_vif.is_separate) move_apart();
    p_sequencer.partner.exit_hold_clocks = HOLD_CLOCKS;
    repeat (ROUNDS) play_round("");
    finish_scene("exit_waits_past_early_stall");
    finish_scene("exit_waits_past_late_stall");
    finish_scene("exit_stalled_on_both_sides_of_answer");
    p_sequencer.partner.exit_hold_clocks = 0;
    settle();
  endtask

  protected virtual task play_round(string scene);
    int unsigned kind = $urandom_range(3);
    if (scene == "exit_waits_past_late_stall") kind = 0;
    if (scene == "exit_stalled_on_both_sides_of_answer") kind = 1;
    if (scene == "exit_waits_past_early_stall") kind = 2;
    case (kind)
      0: stall_behind_answer();
      1: stall_on_both_sides();
      default: begin
        has_second_stall = $urandom_range(1);
        if (scene == "") super.play_round(scene);
        else play_round_with_words(scene);
      end
    endcase
  endtask

  // Words follow each other closely here, so that some of them meet the
  // stall
  local task play_round_with_words(string scene);
    layer_config remote_phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned usual_percent = remote_phy.valid_percent;
    int unsigned usual_least = remote_phy.gap_delay.minimum;
    int unsigned usual_most = remote_phy.gap_delay.maximum;
    remote_phy.valid_percent = 100;
    remote_phy.gap_delay.set_range(0, 0);
    super.play_round(scene);
    remote_phy.valid_percent = usual_percent;
    remote_phy.gap_delay.set_range(usual_least, usual_most);
  endtask

  // RDI may have left Active by now
  protected virtual task follow_stall();
    if (!has_second_stall) return;
    wait_clocks($urandom_range(REST_MOST, REST_LEAST));
    if (!fdi_has_left && !rdi_has_left) move_phy();
  endtask

  protected virtual task move_phy();
    layer_stall_sequence stall = layer_stall_sequence::type_id::create("stall");
    stall.start(p_sequencer.rdi_sequencer, this);
  endtask

  // Our answer waits for a credit, so the first stall ends before it and FDI
  // can't have left yet. The second one always occurs
  local task stall_on_both_sides();
    sideband_msg_e request;
    settle();
    begin_words();
    spend_credits();
    watch_exit();
    let_remote_ask(request);
    wait_clocks($urandom_range(REST_MOST, REST_LEAST));
    move_phy();
    let_go();
    wait_for_message(SidebandDirectionToRemote,
                     sideband_message_table::get().response_to(request));
    wait_clocks($urandom_range(REST_MOST, REST_LEAST));
    if (!fdi_has_left && !rdi_has_left)
      situation_log::note("exit_stalled_on_both_sides_of_answer");
    move_phy();
    wait (fdi_has_left);
    hurry_phy();
    end_words();
  endtask

  local task stall_behind_answer();
    sideband_msg_e request;
    settle();
    begin_words();
    watch_exit();
    let_remote_ask(request);
    wait_for_message(SidebandDirectionToRemote,
                     sideband_message_table::get().response_to(request));
    wait_clocks($urandom_range(STALL_MOST));
    move_phy();
    wait (fdi_has_left);
    hurry_phy();
    end_words();
  endtask
endclass
