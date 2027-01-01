// Software sets a timeout of a few clocks for a remote access. The request
// alone takes about that long to leave, and the remote has the whole time after
// it. The timeout has its usual length whenever the link comes up
class adapter_short_timeout_sequence extends adapter_base_sequence;
  localparam int unsigned ACCESSES = 60;

  // In clocks of the widest sideband
  localparam int unsigned SHORTEST = 1;
  localparam int unsigned LONGEST = 8;

  // Late answers have arrived by then
  localparam int unsigned CLOCKS_BETWEEN = 60;

  // Set by the test
  adapter_register_driver settings;
  adapter_env_config cfg;
  int unsigned timeout_cycles;

  // One access in this many has the usual timeout, for cases in which almost
  // none is answered in the short one. With 15 consecutive lost accesses the
  // link would go down. 0 stands for never
  int unsigned usual_time_every;

  // Set where a single timeout ends the link. The next one comes up with the
  // usual timeout, as its handshakes take longer than the short one
  bit link_may_fail;

  `uvm_object_utils(adapter_short_timeout_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    for (int unsigned i = 1; i <= ACCESSES; i++) begin
      bring_back_link();
      if (usual_time_every != 0 && i % usual_time_every == 0)
        choose_time(timeout_cycles);
      else
        choose_time(scale_to_sideband($urandom_range(LONGEST, SHORTEST)));
      send_good_access();
      if (link_may_fail) begin
        choose_time(timeout_cycles);
        settle();
      end
      else wait_clocks(scale_to_sideband(CLOCKS_BETWEEN));
    end
    choose_time(timeout_cycles);
    settle();
  endtask

  // Handshakes of a new link need the usual timeout
  local task bring_back_link();
    if (p_sequencer.fdi_sequencer.link.status == StatusActive) return;
    choose_time(timeout_cycles);
    settle();
  endtask

  local task choose_time(int unsigned clocks);
    cfg.set_timeouts(clocks);
    settings.set_timeout(clocks);
    wait_clocks(CLOCKS_BETWEEN);
  endtask
endclass
