// Both dies have agreed on an exit, and the Protocol Layer takes longer than a
// timeout to close its receiver. The spec has no limit for it. The open Active
// request has no meaning any more, so nothing may time out
class adapter_slow_receiver_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 3;
  localparam int unsigned STEP_MOST = 30;

  // In percent of the timeout, the time for which the receiver stays open and
  // RDI up
  localparam int unsigned OPEN_LEAST = 120;
  localparam int unsigned OPEN_MOST = 160;
  localparam int unsigned STAY = 300;

  `uvm_object_utils(adapter_slow_receiver_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("receiver_open_past_timeout");
    repeat (ROUNDS) begin
      settle();
      keep_receiver_open();
    end
    settle();
  endtask

  local task keep_receiver_open();
    layer_config above = p_sequencer.fdi_sequencer.cfg;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    sideband_msg_e way_down = pick_exit();
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    begin_entry();
    wait_for_both_sent();
    above.keeps_receiver_open = 1;
    wait_clocks($urandom_range(STEP_MOST));
    slow_phy(share(STAY));
    ask_remote(way_down, 0);
    wait_for_message(SidebandDirectionToRemote,
                     sideband_message_table::get().response_to(way_down));
    wait_clocks(share($urandom_range(OPEN_MOST, OPEN_LEAST)));
    if (is_up(p_sequencer.rdi_sequencer.link.status) &&
        fdi.status inside {StatusReset, StatusRetrain})
      situation_log::note("receiver_open_past_timeout");
    above.keeps_receiver_open = 0;
    hurry_phy();
    wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
    p_sequencer.partner.withholds.delete();
    wait fork;
  endtask
endclass
