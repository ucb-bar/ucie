// Remote never answers a request, and keeps sending Stalls that belong to
// other messages. Only "the corresponding Stall response" restarts the time of
// a request, so the Adapter still has to give up in time
class adapter_foreign_stall_sequence extends adapter_timeout_sequence;
  // Stall that fits the request arrives once before the others, and then
  // the time runs from there
  rand bit fits_once;

  // Request never leaves for lack of a credit. No message can answer it
  // then, so no Stall fits
  rand bit is_held_back;

  // Enough Stalls to extend a wait that accepts any of them to more than twice
  // its limit. A Retimer sends one in half of the timeout
  localparam int unsigned STALLS_SENT = 8;
  localparam int unsigned GAP_LEAST_PERCENT = 35;
  localparam int unsigned GAP_MOST_PERCENT = 50;

  // Advertisement of a new link uses the one credit that is left
  localparam int unsigned CREDITS_FOR_OFFER = 1;

  constraint an_open_wait_c {
    missing dist {SidebandMsgAdvCapAdapter := 1, SidebandMsgLinkMgmtAdapter0ReqActive := 1,
                  SidebandMsgLinkMgmtAdapter0RspActive := 3,
                  SidebandMsgLinkMgmtAdapter0RspLinkReset := 2,
                  SidebandMsgLinkMgmtAdapter0RspDisable := 2};
    stalls == 0;
  }
  constraint only_a_request_is_held_back_c {
    is_held_back -> missing inside {SidebandMsgLinkMgmtAdapter0RspActive,
                                    SidebandMsgLinkMgmtAdapter0RspLinkReset,
                                    SidebandMsgLinkMgmtAdapter0RspDisable};
    is_held_back -> !fits_once;
  }

  `uvm_object_utils(adapter_foreign_stall_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task prepare_link();
    `uvm_info("foreign_stalls", $sformatf(
        "%s, the request %s", fits_once ? "one that fits" : "none that fits",
        is_held_back ? "held back" : "sent"), UVM_LOW)
    if (is_held_back && missing == SidebandMsgLinkMgmtAdapter0RspActive) begin
      // Remote still answers for the old link
      p_sequencer.partner.withholds[missing] = 0;
      settle();
      spend_credits(CREDITS_FOR_OFFER);
      p_sequencer.partner.withholds[missing] = 1;
    end
    super.prepare_link();
  endtask

  protected virtual task prepare_request();
    if (is_held_back && missing != SidebandMsgLinkMgmtAdapter0RspActive)
      spend_credits();
  endtask

  protected virtual task disturb_wait();
    wait_for_start();
    if (fits_once) begin
      pause();
      if (!is_over) send_stall(stalled_message());
    end
    repeat (STALLS_SENT) begin
      pause();
      if (is_over) return;
      send_stall(pick_foreign());
    end
  endtask

  local task pause();
    int unsigned clocks = int'(timeout / clock_period);
    #($urandom_range(clocks * GAP_MOST_PERCENT / 100,
                     clocks * GAP_LEAST_PERCENT / 100) * clock_period);
  endtask

  protected virtual task wait_for_start();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    if (!is_held_back) begin
      super.wait_for_start();
      return;
    end
    if (missing == SidebandMsgLinkMgmtAdapter0RspActive) begin
      p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
      while (!p_sequencer.partner.is_agreed() && !is_over) #(clock_period);
    end else
      while (!is_exit_asked(fdi.request) && !is_over) #(clock_period);
  endtask

  local function bit is_exit_asked(logic [3:0] request);
    return request inside {RequestLinkReset, RequestDisabled};
  endfunction

  // If the remote's own request is missing, the Stall of its answer to ours
  // counts as well, since both belong to the Active entry
  local function sideband_msg_e pick_foreign();
    sideband_msg_e others[$] = {
        SidebandMsgLinkMgmtAdapter0RspActive, SidebandMsgLinkMgmtAdapter0RspLinkReset,
        SidebandMsgLinkMgmtAdapter0RspDisable, SidebandMsgLinkMgmtAdapter0RspL1,
        SidebandMsgLinkMgmtAdapter0RspL2, SidebandMsgLinkMgmtAdapter0RspPmnak};
    if (!is_held_back) others = others.find(other) with (other != missing);
    if (missing == SidebandMsgLinkMgmtAdapter0ReqActive)
      others = others.find(other) with (other != SidebandMsgLinkMgmtAdapter0RspActive);
    if (missing != SidebandMsgAdvCapAdapter) others.push_back(SidebandMsgAdvCapAdapter);
    return others[$urandom_range(others.size() - 1)];
  endfunction
endclass
