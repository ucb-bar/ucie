// The remote requests an exit while our side still waits for its answer for
// Active. That answer arrives in the clocks in which RDI enters LinkReset or
// Disabled. RDI stalls before that, so only an Adapter with a fault takes FDI
// to Active then
class adapter_late_pass_sequence extends adapter_late_active_sequence;
  // Clocks after which the Adapter has acknowledged the stall
  localparam int unsigned STEP_CLOCKS = 8;

  `uvm_object_utils(adapter_late_pass_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task lose_rdi_on_entry();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    sideband_msg_e request = pick_exit();
    int unsigned usual_early_release = phy.early_release_percent;
    int unsigned usual_carry_on = phy.carry_on_percent;
    take_link_down();
    listen_anew();
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    ask_above(RequestActive);
    wait_for_both_sent();
    phy.holds_stall = 1;
    phy.early_release_percent = 0;
    phy.carry_on_percent = 0;
    ask_remote(request, 0);
    watch_exit();
    wait (rdi.asks_for_stall);
    wait_clocks(STEP_CLOCKS);
    fork
      hand_over(SidebandMsgLinkMgmtAdapter0RspActive);
      note_rise();
      release_rdi();
    join
    phy.early_release_percent = usual_early_release;
    phy.carry_on_percent = usual_carry_on;
    p_sequencer.partner.withholds.delete();
    wait fork;
  endtask

  local task note_rise();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    realtime began_at = $realtime;
    wait (is_up(fdi.status) || rdi_has_left);
    if (is_up(fdi.status)) rise = int'(($realtime - began_at) / clock_period);
  endtask

  local task release_rdi();
    int wait_time = rise - fall - $urandom_range(AHEAD_MOST);
    realtime told_at;
    if (wait_time > 0) wait_clocks(wait_time);
    told_at = $realtime;
    p_sequencer.rdi_sequencer.cfg.holds_stall = 0;
    wait (rdi_has_left);
    fall = int'(($realtime - told_at) / clock_period);
  endtask
endclass
