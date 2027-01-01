// Remote never sends its capabilities, and RDI passes through Retrain
// before the Adapter gives up. "The timer only increments while RDI is in
// Active state", so the times in Active add up. In other rounds the remote
// never answers an exit request, whose time continues through the Retrain
class adapter_retrained_wait_sequence extends adapter_timeout_sequence;
  rand int unsigned retrains;

  // In percent of the timeout, the total time in Active before the last
  // Retrain. A timer that starts from 0 after it ends more than half a timeout
  // too late
  localparam int unsigned BEFORE_LAST_LEAST = 65;
  localparam int unsigned BEFORE_LAST_MOST = 90;
  localparam int unsigned RETRAINS_MOST = 5;

  constraint the_exchange_or_an_exit_c {
    missing dist {SidebandMsgAdvCapAdapter := 2, SidebandMsgLinkMgmtAdapter0RspLinkReset := 1,
                  SidebandMsgLinkMgmtAdapter0RspDisable := 1};
    stalls == 0;
  }
  constraint once_or_more_c {
    retrains dist {1 := 1, [2:RETRAINS_MOST] :/ 2};
  }

  `uvm_object_utils(adapter_retrained_wait_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task disturb_wait();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    int unsigned clocks = int'(timeout / clock_period);
    int unsigned share = clocks * $urandom_range(BEFORE_LAST_MOST,
                                                 BEFORE_LAST_LEAST) / 100;
    `uvm_info("retrains", $sformatf("%0d, %0d of %0d clocks before the last",
                                    retrains, share, clocks), UVM_LOW)
    wait_for_start();
    repeat (retrains) begin
      #(share / retrains * clock_period);
      if (is_over) return;
      command_phy(StatusRetrain);
      rdi.wait_for_status(StatusRetrain);
      rdi.wait_for_status(StatusActive);
    end
  endtask
endclass
