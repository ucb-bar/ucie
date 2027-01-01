// Request of the remote from the last link arrives with RDI down, and FDI
// hasn't been in that state since RDI went down. "The lower layer transitions
// to the Disabled state [...] when requested by the remote Link partner", and
// the same applies to LinkReset. So FDI has to enter it, whichever states it
// had before
class adapter_second_exit_sequence extends adapter_open_request_sequence;
  typedef enum int {
    // RDI enters LinkReset with FDI still in its first Reset
    MomentLinkResetFromReset,

    // Both were in Disabled, and pass through Reset to LinkReset without a link
    MomentDisableOnceMore
  } moment_e;

  localparam int unsigned ROUNDS_EACH = 6;
  localparam int unsigned BEHIND_MOST = 12;
  localparam realtime NEVER = -1s;

  // Clocks after which FDI must have followed
  localparam int unsigned REST_CLOCKS = 200;

  `uvm_object_utils(adapter_second_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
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
      `uvm_info("second_exit", rows[i].name(), UVM_LOW)
      if (rows[i] == MomentLinkResetFromReset) go_down_early();
      else go_down_twice();
      ask_behind(rows[i]);

      // Protocol Layer may be waiting for the next link by now
      p_sequencer.rdi_sequencer.cfg.holds_start = 0;

      // If FDI hasn't followed nothing changes any more, and the check at the
      // end of the run reports it
      if (rdi.status == StatusLinkReset && fdi.status == StatusReset) return;
      wait fork;
    end
    settle();
  endtask

  // PHY of the remote requests LinkReset on a link that has just trained
  local task go_down_early();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    clock_reset_vif.apply_reset();
    wait (!rdi.is_present);
    wait (rdi.is_present);
    command_phy(StatusLinkReset);
    rdi.wait_for_status(StatusLinkReset);
  endtask

  local task go_down_twice();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    ask_above(RequestDisabled);
    wait (rdi.status == StatusDisabled && fdi.status == StatusDisabled);
    p_sequencer.rdi_sequencer.cfg.holds_start = 1;
    ask_above(RequestActive);
    wait (rdi.status == StatusReset && fdi.status == StatusReset);
    ask_above(RequestLinkReset);
    rdi.wait_for_status(StatusLinkReset);
    wait_clocks($urandom_range(BEHIND_MOST));
  endtask

  local task ask_behind(moment_e moment);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    bit is_linkreset = moment == MomentLinkResetFromReset;
    realtime went_down_at = $realtime;
    realtime was_there_at = NEVER;
    realtime heard_at;
    fork
      repeat (REST_CLOCKS) begin
        if (was_there_at == NEVER &&
            (fdi.status == StatusDisabled ||
             is_linkreset && fdi.status == StatusLinkReset))
          was_there_at = $realtime;
        wait_clocks(1);
      end
    join_none
    hand_over(is_linkreset ? SidebandMsgLinkMgmtAdapter0ReqLinkReset
                           : SidebandMsgLinkMgmtAdapter0ReqDisable, 1);
    heard_at = $realtime;
    if (rdi.status == StatusLinkReset && was_there_at == NEVER)
      situation_log::note(moment.name());
    wait_clocks(REST_CLOCKS);
    `uvm_info("second_exit", $sformatf(
        "RDI down at %0t, request received at %0t, FDI in the state at %0t",
        went_down_at, heard_at, was_there_at), UVM_LOW)
  endtask
endclass
