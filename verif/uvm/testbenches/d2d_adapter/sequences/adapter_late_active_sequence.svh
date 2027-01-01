// RDI enters LinkError in the clocks in which FDI enters Active. An Adapter may
// still show Active then, but not for long
class adapter_late_active_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 12;

  // Clocks by which RDI has to fail before FDI enters Active
  localparam int unsigned AHEAD_MOST = 2;

  // Clocks from the last answer until FDI is up, and from the command until RDI
  // fails. Both depend on the clock rates and are measured in the earlier
  // rounds
  localparam int FIRST_RISE = 20;
  localparam int FIRST_FALL = 5;

  protected int rise = FIRST_RISE;
  protected int fall = FIRST_FALL;

  `uvm_object_utils(adapter_late_active_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    slow_phy(0);
    repeat (ROUNDS) begin
      settle();
      lose_rdi_on_entry();
    end
    hurry_phy();
    settle();
  endtask

  protected virtual task lose_rdi_on_entry();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    int wait_time = rise - fall - $urandom_range(AHEAD_MOST);
    realtime began_at, rose_at, told_at;
    take_link_down();
    listen_anew();
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    ask_above(RequestActive);
    wait_for_both_sent();
    began_at = $realtime;
    fork
      hand_over(SidebandMsgLinkMgmtAdapter0RspActive);
      begin
        wait (is_up(fdi.status) || fdi.status == StatusLinkError);
        rose_at = $realtime;
        if (is_up(fdi.status)) rise = int'((rose_at - began_at) / clock_period);
      end
      begin
        if (wait_time > 0) wait_clocks(wait_time);
        told_at = $realtime;
        fork command_phy(StatusLinkError); join_none
        wait (rdi.status == StatusLinkError);
        fall = int'(($realtime - told_at) / clock_period);
      end
    join
    p_sequencer.partner.withholds.delete();
    wait fork;
  endtask
endclass
