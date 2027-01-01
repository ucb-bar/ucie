// Remote's Adapter requests LinkReset or Disabled while the design's Active
// request is pending, and its PHY uses most of the time limit to respond to the
// end of the link. The older request times out in the meantime, and RDI has to
// stay in the requested state
class overtaken_active_test extends overtaken_request_test;
  localparam int unsigned ROUNDS = 4;

  `uvm_component_utils(overtaken_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function int unsigned pause_ns();
    return $urandom_range(time_limit() / 2, time_limit() / 4);
  endfunction

  protected function int unsigned time_limit();
    return $rtoi(SHORT_TIMEOUT * logical_phy_config::CLOCK_PERIOD / 1ns);
  endfunction

  protected virtual task run_races();
    repeat (ROUNDS) begin
      env.remote.choices.extra_end_delay = 0.9 * time_limit() * 1ns;
      overtake(OvertakenReqActive,
               $urandom_range(1) ? OvertakingEventRemoteLinkReset : OvertakingEventRemoteDisabled);
      env.remote.choices.extra_end_delay = 0;
      bring_up_link();
      exchange_data();
    end
  endtask

  virtual function void check_phase(uvm_phase phase);
    int unsigned judged = env.exit_answers.overtaken_judged;
    int unsigned set_apart = env.exit_answers.overtaken_set_apart;
    super.check_phase(phase);
    if (is_followed_up()) begin
      if (set_apart == 0)
        `uvm_error("active_superseded",
                   "expected a request that was set apart, actual none")
    end else if (judged != ROUNDS || set_apart != 0)
      `uvm_error("active_superseded", $sformatf(
          "expected %0d requests checked and 0 excluded, actual %0d and %0d",
          ROUNDS, judged, set_apart))
  endfunction

  protected virtual function bit is_followed_up();
    return 0;
  endfunction
endclass
