// The remote requests LinkReset or Disabled and gets our answer, and at that
// moment RDI stalls for a Retrain. The remote sends until its own side has
// left, and every word up to the end of Active has to reach FDI
class adapter_last_words_sequence extends adapter_stalled_answer_sequence;
  // Steps from our answer to the stall
  localparam int unsigned WAIT_STEPS = 12;

  // Stall lasts until this many words have arrived during it. A receive
  // clock that stops may bring none, so the stall ends after this share of the
  // timeout at the latest
  localparam int unsigned WORDS_MOST = 20;
  localparam int unsigned STALL_PERCENT = 40;

  // Set by the test
  adapter_data_scoreboard scoreboard;

  local bit asks_for_disabled;

  `uvm_object_utils(adapter_last_words_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("words_in_stall_behind_link_reset");
    situation_log::expect_one("words_in_stall_behind_disabled");
    repeat (ROUNDS) play_round("");
    finish_scene("words_in_stall_behind_link_reset");
    finish_scene("words_in_stall_behind_disabled");
    settle();
  endtask

  protected virtual function sideband_msg_e pick_exit();
    return asks_for_disabled ? SidebandMsgLinkMgmtAdapter0ReqDisable
                             : SidebandMsgLinkMgmtAdapter0ReqLinkReset;
  endfunction

  protected virtual task play_round(string scene);
    sideband_msg_e request;
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned words, wanted;
    asks_for_disabled = !asks_for_disabled;
    settle();
    begin_words();
    watch_exit();
    let_remote_ask(request);
    wait_for_message(SidebandDirectionToRemote,
                     sideband_message_table::get().response_to(request));
    words = scoreboard.words_in_stall;
    wanted = $urandom_range(WORDS_MOST, 1);
    wait_clocks($urandom_range(WAIT_STEPS));
    phy.holds_stall = 1;
    fork
      move_phy();
      begin
        repeat (share(STALL_PERCENT)) begin
          if (scoreboard.words_in_stall - words >= wanted || rdi_has_left)
            break;
          wait_clocks(1);
        end
        phy.holds_stall = 0;
      end
    join
    wait (fdi_has_left);
    if (scoreboard.words_in_stall != words)
      situation_log::note({"words_in_stall_behind_",
                           asks_for_disabled ? "disabled" : "link_reset"});
    hurry_phy();
    end_words();
  endtask
endclass
