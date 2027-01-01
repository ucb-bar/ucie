// Software triggers a mailbox access after the Adapter has raised lp_linkerror,
// with RDI still in Active. In other rounds its request has been waiting for a
// credit of the PHY or of the remote, and the credits arrive now. Neither
// request may leave
class adapter_error_request_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned NEW_TRIGGER_PERCENT = 70;
  localparam int unsigned AT_ONCE_PERCENT = 60;
  localparam int unsigned UNSEEN_PERCENT = 40;
  localparam int unsigned STARVED_PERCENT = 40;

  // Credits that the remote gives as the link comes up
  localparam int unsigned REMOTE_CREDITS = 4;

  // Clocks after the error that are still before RDI leaves Active
  localparam int unsigned AT_ONCE_MOST = 4;

  // Clocks from the error on FDI to the one on RDI, and a few more
  localparam int unsigned CROSSING_MOST = 10;
  localparam int unsigned LATER_MOST = 120;
  localparam int unsigned CREDITS_COME_MOST = 30;

  // Clocks for the access to reach the queue in which it waits
  localparam int unsigned WAITING_CLOCKS = 20;

  // Set by the test
  virtual rdi_if rdi_vif;

  `uvm_object_utils(adapter_error_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("access_after_link_error_raised");
    situation_log::expect_one("credit_after_link_error_raised");
    repeat (ROUNDS) begin
      settle();
      if ($urandom_range(99) < NEW_TRIGGER_PERCENT) trigger_in_error();
      else fail_beside_waiting();
      let_go();
      settle();
      send_good_access();
    end
    settle();
  endtask

  local task trigger_in_error();
    int unsigned most = $urandom_range(99) < AT_ONCE_PERCENT ? AT_ONCE_MOST
                                                              : LATER_MOST;
    int unsigned gap = $urandom_range(most);

    // In the clocks around the one in which the error shows
    bit is_unseen = $urandom_range(99) < UNSEEN_PERCENT;
    fork
      raise_link_error();
      begin
        if (is_unseen) wait_clocks($urandom_range(CROSSING_MOST));
        else begin
          wait_for_error();
          wait_clocks(gap);
        end
        if (is_raised_in_active())
          situation_log::note("access_after_link_error_raised");
        send_good_access();
      end
    join
  endtask

  local task fail_beside_waiting();
    sideband_config remote = p_sequencer.remote_sequencer.cfg;
    bit is_starved = $urandom_range(99) < STARVED_PERCENT;
    if (is_starved && $urandom_range(1)) begin
      remote.withholds_credits = 1;
      repeat (REMOTE_CREDITS) send_good_access();
    end else spend_phy_credits();
    fork
      send_good_access();
      begin
        wait_clocks(WAITING_CLOCKS);
        raise_link_error();
      end
      begin
        // In other rounds no credit arrives before the access has ended
        wait_for_error();
        wait_clocks($urandom_range(CREDITS_COME_MOST));
        if (!is_starved) begin
          if (is_raised_in_active())
            situation_log::note("credit_after_link_error_raised");
          let_go();
        end
      end
    join

    // Result shows before the next credit arrives
    if (is_starved) wait_clocks(WAITING_CLOCKS);
    remote.withholds_credits = 0;
  endtask

  local task spend_phy_credits();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    phy.withholds_credits = 1;
    while (p_sequencer.rdi_sequencer.link.credits_owed < phy.lower_config_credits)
      send_good_access();
  endtask

  local function bit is_raised_in_active();
    return rdi_vif.monitor_cb.pins.lp_linkerror === 1 &&
           rdi_vif.monitor_cb.pins.pl_state_sts === StatusActive;
  endfunction

  local task wait_for_error();
    do @(rdi_vif.monitor_cb);
    while (rdi_vif.monitor_cb.pins.lp_linkerror !== 1);
  endtask
endclass
