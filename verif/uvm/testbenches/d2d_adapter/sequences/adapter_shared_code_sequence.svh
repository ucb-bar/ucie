// Our Active request has no answer yet when the remote requests LinkReset and
// FDI enters it. Then the Protocol Layer requests Disabled. The requests for
// Active, LinkReset and Disabled share one message code, and "the source of
// these messages must only have one outstanding request at a time (i.e., one
// outstanding message per "Link Management Request" MsgCode encoding)"
class adapter_shared_code_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 4;
  localparam int unsigned STEP_MOST = 30;

  // Time for which RDI stays up, in percent of the timeout, and the time of the
  // answer to the Active request, if it arrives
  localparam int unsigned STAY_LEAST = 40;
  localparam int unsigned STAY_MOST = 80;
  localparam int unsigned ANSWER_MOST = 20;

  `uvm_object_utils(adapter_shared_code_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("disabled_behind_active_request");
    repeat (ROUNDS) begin
      settle();
      ask_for_both();
    end
    settle();
  endtask

  local task ask_for_both();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    bit is_answered = $urandom_range(1);
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    begin_entry();
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
    wait_clocks($urandom_range(STEP_MOST));
    slow_phy(share($urandom_range(STAY_MOST, STAY_LEAST)));
    ask_remote(SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
    fdi.wait_for_status(StatusLinkReset);
    wait_clocks($urandom_range(STEP_MOST));
    ask_above(RequestDisabled);
    if (is_up(rdi.status))
      situation_log::note("disabled_behind_active_request");
    wait_clocks(share($urandom_range(ANSWER_MOST)));
    if (is_answered) p_sequencer.partner.release_answer();
    wait (is_link_down(rdi.status));
    hurry_phy();
    p_sequencer.partner.withholds.delete();
    wait fork;
  endtask
endclass
