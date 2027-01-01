// The remote requests LinkReset or Disabled while the link trains, and the
// training ends without a link. No remote is left to agree, so FDI has to enter
// that state alone. The next link then has to reach Active and stay there
class adapter_lost_exit_sequence extends adapter_open_request_sequence;
  rand int unsigned rounds;
  constraint some_rounds_c { rounds inside {[4:8]}; }

  // From a request that is still in flight to one that arrived long ago
  localparam int unsigned DELAY_MOST = 600;

  `uvm_object_utils(adapter_lost_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("link_reset_in_failed_training");
    situation_log::expect_one("disable_in_failed_training");
    repeat (rounds) begin
      lose_request();
      settle();
    end
  endtask

  local task lose_request();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status link = p_sequencer.rdi_sequencer.link;
    bit is_linkreset = $urandom_range(1);
    sideband_msg_e request = is_linkreset ? SidebandMsgLinkMgmtAdapter0ReqLinkReset
                                              : SidebandMsgLinkMgmtAdapter0ReqDisable;
    phy.holds_training = 1;
    phy.fails_training = 1;
    take_link_down();
    fork
      begin
        state_status_e reached;
        request_state(RequestActive, reached);
      end
    join_none
    wait (link.status === StatusReset && link.is_training);
    listen_anew();
    wait_a_while();
    ask_remote(request, 0);
    wait_a_while();
    phy.holds_start = 1;
    phy.holds_training = 0;
    link.wait_for_training_end();
    if (was_heard(SidebandDirectionFromRemote, request))
      situation_log::note(is_linkreset ? "link_reset_in_failed_training"
                                       : "disable_in_failed_training");
    phy.fails_training = 0;
    wait_a_while();
    phy.holds_start = 0;
    wait fork;
  endtask

  local task wait_a_while();
    #($urandom_range(DELAY_MOST) * 1ns);
  endtask
endclass
