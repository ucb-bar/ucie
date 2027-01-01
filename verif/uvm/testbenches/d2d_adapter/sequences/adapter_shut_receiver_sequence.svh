// Remote has requested Active, and our Protocol Layer is slow to open its
// receiver. It requests Disabled instead, and the dies agree on that. When the
// receiver finally opens it has to close again, with the answer for Active
// still missing. That answer "must only be sent after the Adapter has sampled"
// an open receiver, so none may leave any more, and FDI enters Disabled
class adapter_shut_receiver_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned STEP_MOST = 40;

  // Long enough for an answer that is late
  localparam int unsigned REST_CLOCKS = 100;

  `uvm_object_utils(adapter_shut_receiver_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("receiver_shuts_before_active_answer");
    for (int round = 0; round < ROUNDS; round++) begin
      settle();
      change_mind(round % 2 == 0);
    end
    settle();
  endtask

  // Around the agreement, or certainly after it
  local task change_mind(bit waits_for_agreement);
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    layer_config above = p_sequencer.fdi_sequencer.cfg;
    take_link_down();
    wait (is_link_down(fdi.status) && !fdi.wants_receiver);
    above.keeps_receiver_shut = 1;
    listen_anew();
    ask_above(RequestActive);
    wait_for_message(SidebandDirectionFromRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
    wait (fdi.wants_receiver);
    ask_above(RequestDisabled, 1);
    if (waits_for_agreement)
      wait_for_message(SidebandDirectionFromRemote, SidebandMsgLinkMgmtAdapter0RspDisable);
    wait_clocks($urandom_range(STEP_MOST));
    above.keeps_receiver_shut = 0;
    fdi.wait_for_status(StatusDisabled);
    wait_clocks(REST_CLOCKS);
    wait fork;
  endtask
endclass
