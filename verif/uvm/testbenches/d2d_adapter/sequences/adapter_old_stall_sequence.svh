// PHY ends a stall long before it takes RDI out of Active. In between the
// remote requests an exit and gets our answer. The old stall doesn't show that
// the remote has sent its last word, but once RDI leaves FDI has to follow in
// time
class adapter_old_stall_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 6;
  localparam int unsigned STEP_MOST = 20;

  // Long enough for the request and the answer
  localparam int unsigned GAP_LEAST = 100;
  localparam int unsigned GAP_MOST = 300;

  `uvm_object_utils(adapter_old_stall_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned percent = phy.early_release_percent;
    int unsigned least = phy.early_release_gap.minimum;
    int unsigned most = phy.early_release_gap.maximum;
    situation_log::expect_one("exit_out_of_old_stall");
    repeat (ROUNDS) begin
      phy.early_release_percent = percent;
      phy.early_release_gap.set_range(least, most);
      settle();
      phy.early_release_percent = 100;
      phy.early_release_gap.set_range(GAP_LEAST, GAP_MOST);
      agree_behind_stall();
    end
    phy.early_release_percent = percent;
    phy.early_release_gap.set_range(least, most);
    settle();
  endtask

  local task agree_behind_stall();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    state_status_e target;
    if (!std::randomize(target) with {
          target inside {StatusRetrain, StatusLinkReset, StatusDisabled};
        }) `uvm_fatal("randomize", "way out of Active")
    fork
      command_phy(target);
    join_none
    wait (rdi.has_stall_ended || !is_up(rdi.status));
    wait_clocks($urandom_range(STEP_MOST));
    if (is_up(rdi.status)) ask_remote(pick_exit(), 0);
    wait (is_link_down(rdi.status));
    wait fork;
  endtask
endclass
