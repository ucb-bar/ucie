// Link ends in the clocks in which the timeout of an open access ends. The
// remote never answers, and software allows only one lost access. No timeout
// may be counted, as the link was down by then
class adapter_cut_timeout_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;

  // Clocks from the command to the state. LinkError follows at once, and the
  // other states follow after the handshake that empties the data path
  localparam int unsigned ERROR_LEAD = 6;
  localparam int unsigned STALL_LEAD_LEAST = 14;
  localparam int unsigned STALL_LEAD_MOST = 26;

  // Clocks between the end of the link and the timeout
  localparam int NEAR_CLOCKS = 3;

  // Set by the test
  virtual rdi_if rdi_vif;
  int unsigned timeout_cycles;

  `uvm_object_utils(adapter_cut_timeout_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("link_goes_with_the_timeout");
    repeat (ROUNDS) begin
      settle();
      cut_access();
    end
    settle();
  endtask

  local task cut_access();
    bit is_error = $urandom_range(2) == 0;
    int unsigned lead = is_error ? $urandom_range(ERROR_LEAD)
                                 : $urandom_range(STALL_LEAD_MOST,
                                                  STALL_LEAD_LEAST);
    fork
      send_good_access();
      begin
        realtime sent_at;
        int apart;
        wait_for_request(1);
        wait_for_request(0);
        sent_at = $realtime;
        repeat (timeout_cycles - lead) @(posedge clock_reset_vif.clock);

        // If the link is already down the timeout occurred first
        command_phy(is_error ? StatusLinkError : StatusLinkReset);
        wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
        apart = int'(($realtime - sent_at) / 1ns) - int'(timeout_cycles);
        if (apart inside {[-NEAR_CLOCKS:NEAR_CLOCKS]})
          situation_log::note("link_goes_with_the_timeout");
      end
    join
  endtask

  local task wait_for_request(bit is_there);
    do @(rdi_vif.monitor_cb);
    while (rdi_vif.monitor_cb.pins.lp_cfg_vld !== is_there);
  endtask
endclass
