// Both dies have agreed on Active, or are about to, as the remote requests
// LinkReset or Disabled. "The lower layer is permitted to transition through
// Active State, and when it does, Active state exit conditions apply"
class adapter_passed_active_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 16;
  localparam int unsigned STEP_MOST = 4;

  `uvm_object_utils(adapter_passed_active_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("active_passed_on_way_down");
    repeat (ROUNDS) begin
      settle();
      ask_before_answer();
    end
    settle();
  endtask

  local task ask_before_answer();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    sideband_adapter_partner::exit_e target =
        $urandom_range(1) ? sideband_adapter_partner::ExitToDisabled
                          : sideband_adapter_partner::ExitToLinkReset;
    take_link_down();
    listen_anew();
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    ask_above(RequestActive);
    wait_for_both_sent();
    wait_clocks($urandom_range(STEP_MOST));
    if (!p_sequencer.partner.request_exit(target))
      `uvm_error("not_asked", "expected the remote to request an exit")
    wait_clocks($urandom_range(STEP_MOST));
    p_sequencer.partner.release_answer();
    wait (fdi.status inside {StatusLinkReset, StatusDisabled});
    wait fork;
  endtask
endclass
