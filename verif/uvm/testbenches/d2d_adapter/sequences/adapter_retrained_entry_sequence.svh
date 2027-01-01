// RDI passes through Retrain while the two Adapters enter Active. "All Link
// Management message requests have an associated response", and one is
// outstanding at a time, so each open request stays valid. The remote doesn't
// send its request again where it isn't needed
class adapter_retrained_entry_sequence extends adapter_open_request_sequence;
  typedef enum int {
    // Retrain occurs before our answer to the remote
    EntryRequestedBefore,

    // Our answer has left, and FDI isn't in Active yet
    EntryAnsweredBefore,

    // The remote answers our request only after the Retrain
    EntryAnsweredLate,

    // Its answer is on the wires as the Retrain occurs
    EntryAnswerCrosses,

    // One of the first three, with a second Retrain
    EntryRetrainedTwice,

    // Time of our request continues through the Retrain
    EntryNeverAnswered
  } entry_e;

  localparam int unsigned ROUNDS_EACH = 2;
  localparam int unsigned ROUNDS_CROSSING = 8;
  localparam int unsigned STEP_MOST = 30;
  localparam int unsigned CROSSING_MOST = 30;
  localparam int unsigned ARRIVAL_MOST = 4;

  // In percent of the timeout, until the late answer, or until the Retrain of a
  // request that never gets one
  localparam int unsigned LATE_MOST = 10;
  localparam int unsigned OPEN_LEAST = 10;
  localparam int unsigned OPEN_MOST = 80;

  // For a row whose case didn't occur, as the link went down before it
  localparam int unsigned EXTRA_MOST = 20;

  sideband_link_checker link_checker;

  // Set by a test that needs one of them
  entry_e only_row;
  bit has_only_row;

  `uvm_object_utils(adapter_retrained_entry_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // Runs every row, or the one that the command line names. A run only proves
  // something about a row if its case occurred
  virtual task body();
    entry_e rows[$];
    entry_e each_once[$];
    string wanted;
    entry_e row = row.first();
    void'($value$plusargs("entry=%s", wanted));
    if (has_only_row) wanted = only_row.name();
    repeat (row.num()) begin
      if (wanted inside {"", row.name()})
        repeat (row == EntryAnswerCrosses ? ROUNDS_CROSSING : ROUNDS_EACH)
          rows.push_back(row);
      row = row.next();
    end
    foreach (rows[i]) situation_log::expect_one({"retrained_", rows[i].name()});
    rows.shuffle();
    foreach (rows[i]) try_row(rows[i]);
    each_once = rows.unique();
    foreach (each_once[i]) begin
      string moment = {"retrained_", each_once[i].name()};
      for (int extra = 0; extra < EXTRA_MOST; extra++)
        if (situation_log::times(moment) == 0) try_row(each_once[i]);
      if (situation_log::times(moment) == 0)
        `uvm_error("not_tried", $sformatf(
            "expected %s at least once, actual never", moment))
    end
    settle();
  endtask

  local task try_row(entry_e row);
    settle();
    `uvm_info("entry", row.name(), UVM_LOW)
    retrain_entry(row, row);
    p_sequencer.partner.new_request_percent = 50;
  endtask

  local task retrain_entry(entry_e entry, entry_e row);
    int unsigned retrains = 1;
    if (entry == EntryRetrainedTwice) begin
      randcase
        1: entry = EntryRequestedBefore;
        1: entry = EntryAnsweredBefore;
        1: entry = EntryAnsweredLate;
      endcase
      retrains = 2;
    end
    p_sequencer.partner.new_request_percent = 0;
    case (entry)
      EntryRequestedBefore:    retrain_before_answer(row, retrains);
      EntryAnsweredBefore,
      EntryAnsweredLate:  retrain_unanswered(entry, row, retrains);
      EntryAnswerCrosses: cross_retrain(row);
      default:            never_answer(row);
    endcase
    wait fork;
  endtask

  local task retrain(int unsigned times);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    repeat (times) begin
      wait_clocks($urandom_range(STEP_MOST));
      command_phy(StatusRetrain);
      rdi.wait_for_status(StatusRetrain);
      rdi.wait_for_status(StatusActive);
    end
  endtask

  // Our answer waits for the receiver of our Protocol Layer
  local task retrain_before_answer(entry_e row, int unsigned retrains);
    layer_config above = p_sequencer.fdi_sequencer.cfg;
    int unsigned kept = p_sequencer.partner.requests_kept;
    above.keeps_receiver_shut = 1;
    begin_entry();
    wait_for_message(SidebandDirectionFromRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
    retrain(retrains);
    wait_clocks($urandom_range(share(LATE_MOST)));
    above.keeps_receiver_shut = 0;

    // PHY that stays in Active after its stalls enters the Retrain late
    link_checker.restart_response_times();
    if (p_sequencer.partner.requests_kept == kept + retrains) note(row);
  endtask

  local task retrain_unanswered(entry_e entry, entry_e row,
                                int unsigned retrains);
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    begin_entry();
    if (entry == EntryAnsweredBefore) wait_for_both_sent();
    else wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
    retrain(retrains);
    wait_clocks($urandom_range(share(LATE_MOST)));
    p_sequencer.partner.release_answer();
    note(row);
  endtask

  local task cross_retrain(entry_e row);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    realtime retrained_at;
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    begin_entry();
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
    fork
      command_phy(StatusRetrain);
      begin
        rdi.wait_for_status(StatusRetrain);
        retrained_at = $realtime;
      end
    join_none
    if ($urandom_range(1)) begin
      wait (rdi.status != StatusActive || rdi.is_leaving);
      wait_clocks($urandom_range(CROSSING_MOST));
      p_sequencer.partner.release_answer();
    end else begin
      bit is_lost;
      wait_for_retrain(is_lost);
      p_sequencer.partner.withholds.delete(SidebandMsgLinkMgmtAdapter0RspActive);

      // Next link has no request yet that this answer could belong to
      if (is_lost) return;

      // Answer has left the remote, and the PHY delivers it a moment later
      p_sequencer.partner.forget_question();
      wait_clocks($urandom_range(ARRIVAL_MOST));
      hand_over(SidebandMsgLinkMgmtAdapter0RspActive);
    end
    wait_for_message(SidebandDirectionFromRemote, SidebandMsgLinkMgmtAdapter0RspActive);
    if (rdi.status == StatusRetrain) note(row);
    if (retrained_at != 0)
      `uvm_info("crossing", $sformatf("last bit %0.0f clocks after RDI",
                ($realtime - retrained_at) / clock_period), UVM_LOW)
  endtask

  // PHY that stays in Active after its stalls may take so long that our
  // request times out first
  local task wait_for_retrain(output bit is_lost);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    wait (rdi.status == StatusRetrain || is_link_down(rdi.status));
    is_lost = rdi.status != StatusRetrain;
  endtask

  local task never_answer(entry_e row);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    realtime asked_at;
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    begin_entry();
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
    asked_at = $realtime;
    wait_clocks(share($urandom_range(OPEN_MOST, OPEN_LEAST)));
    if (is_up(rdi.status)) command_phy(StatusRetrain);
    rdi.wait_for_status(StatusLinkError);
    p_sequencer.partner.withholds.delete();
    if ($realtime - asked_at >= timeout_cycles * clock_period) note(row);
  endtask

  local function void note(entry_e row);
    situation_log::note({"retrained_", row.name()});
  endfunction
endclass
