// Both sides request Disabled while FDI is in LinkReset. FDI enters Disabled
// with our answer to the remote, but the remote never answers our request and
// RDI stays up. "If a response is not received within 8ms" still applies to
// that request, so its timeout has to occur
class adapter_both_disabled_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 3;
  localparam int unsigned STEP_MOST = 30;

  // Time for which RDI stays up, in percent of the timeout
  localparam int unsigned STAY_PERCENT = 250;

  `uvm_object_utils(adapter_both_disabled_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("disabled_with_own_request_open");
    repeat (ROUNDS) begin
      settle();
      ask_both();
    end
    settle();
  endtask

  local task ask_both();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    int unsigned waited;
    withhold(SidebandMsgLinkMgmtAdapter0RspDisable);
    listen_anew();
    slow_phy(share(STAY_PERCENT));
    ask_above(RequestLinkReset);
    fdi.wait_for_status(StatusLinkReset);
    ask_above(RequestDisabled);
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqDisable);
    wait_clocks($urandom_range(STEP_MOST));
    ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
    fdi.wait_for_status(StatusDisabled);
    while (is_up(rdi.status) && waited <= share(STAY_PERCENT)) begin
      wait_clocks(1);
      waited++;
      if (waited == share(100))
        situation_log::note("disabled_with_own_request_open");
    end
    hurry_phy();
    p_sequencer.partner.withholds.delete();
    wait (is_link_down(rdi.status));
    wait fork;
  endtask
endclass
