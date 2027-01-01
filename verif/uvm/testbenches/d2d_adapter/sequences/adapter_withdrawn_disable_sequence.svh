// In LinkReset the Protocol Layer requests Disabled while our Active request is
// still open, so no request can be sent to the remote yet. Before that ends the
// Protocol Layer changes its request to Active. The request for Disabled was
// sampled before that, and FDI has to pass through Disabled
class adapter_withdrawn_disable_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 4;
  localparam int unsigned STEP_MOST = 30;

  // Minimum clocks for which Disabled is requested
  localparam int unsigned SEEN_LEAST = 4;

  // Time for which RDI stays up, in percent of the timeout, and the time of the
  // answer to the Active request, if it arrives
  localparam int unsigned STAY_LEAST = 40;
  localparam int unsigned STAY_MOST = 80;
  localparam int unsigned ANSWER_MOST = 20;

  `uvm_object_utils(adapter_withdrawn_disable_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("disabled_taken_back");
    repeat (ROUNDS) begin
      settle();
      take_disabled_back();
    end
    settle();
  endtask

  local task take_disabled_back();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    bit is_answered = $urandom_range(1);
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    begin_entry();
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
    wait_clocks($urandom_range(STEP_MOST));

    // From LinkReset a request for Active would be followed at once
    ask_above(RequestLinkReset);
    slow_phy(share($urandom_range(STAY_MOST, STAY_LEAST)));
    ask_remote(SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
    fdi.wait_for_status(StatusLinkReset);
    ask_above(RequestDisabled);
    wait (fdi.request == RequestDisabled || fdi.status != StatusLinkReset);
    wait_clocks($urandom_range(STEP_MOST, SEEN_LEAST));
    if (fdi.status == StatusLinkReset && is_up(rdi.status))
      situation_log::note("disabled_taken_back");
    ask_above(RequestActive, 1);
    wait_clocks(share($urandom_range(ANSWER_MOST)));
    if (is_answered) p_sequencer.partner.release_answer();
    wait (is_link_down(rdi.status));
    hurry_phy();
    p_sequencer.partner.withholds.delete();
    wait fork;
  endtask
endclass
