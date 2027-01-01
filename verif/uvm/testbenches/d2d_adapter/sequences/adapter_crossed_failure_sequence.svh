// RDI enters LinkError again in the clock in which FDI leaves it, as the
// Protocol Layer releases it at that moment. The delays of both aren't known
// here, so each round adjusts its times by the result of the one before
class adapter_crossed_failure_sequence extends adapter_failed_again_sequence;
  // Clocks from the start of the round until the Protocol Layer releases FDI,
  // so that the failure can also be requested before that
  localparam int unsigned RELEASE_AT = 40;
  localparam int unsigned LATEST = 80;
  localparam int unsigned WATCHED_CLOCKS = 120;

  // Clocks from the start of a round to the failure, for each holder
  local int fail_at[holder_e];
  local realtime fdi_left_at;
  local realtime rdi_failed_at;

  `uvm_object_utils(adapter_crossed_failure_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    expect_scenes();
    slow_phy(0);
    settle();
    repeat (ROUNDS) begin
      wait_clocks($urandom_range(REST_CLOCKS));
      if ($urandom_range(1)) fail_on_exit(HolderStallAnswer);
      else fail_on_exit(HolderReceiver);
      driver.permission.asks_for_active = 1;
      settle();
    end
    hurry_phy();
    settle();
  endtask

  protected virtual function void expect_scenes();
    situation_log::expect_one("failed_as_fdi_left_behind_holder_stall_answer");
    situation_log::expect_one("failed_as_fdi_left_behind_holder_receiver");
  endfunction

  local task fail_on_exit(holder_e holder);
    if (!fail_at.exists(holder)) fail_at[holder] = RELEASE_AT;
    fail_first(holder);
    wait_for_reset(holder);
    fork
      watch_both();
      begin
        wait_clocks(RELEASE_AT);
        driver.hold_answer(1, 0);
        driver.hold_answer(0, 0);
      end
      begin
        wait_clocks(fail_at[holder]);
        command_phy(StatusLinkError);
      end
    join
    learn(holder);
  endtask

  // Both states are sampled in the same way, so that the times can be compared
  local task watch_both();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    fdi_left_at = 0;
    rdi_failed_at = 0;
    repeat (WATCHED_CLOCKS) begin
      if (rdi_failed_at == 0 && rdi.status == StatusLinkError)
        rdi_failed_at = rdi.status_since;
      if (fdi_left_at == 0 && fdi.status != StatusLinkError)
        fdi_left_at = fdi.status_since;
      wait_clocks(1);
    end
  endtask

  // FDI doesn't leave if RDI has failed before that, and then the next failure
  // is requested a little later
  local function void learn(holder_e holder);
    int late;
    if (rdi_failed_at == 0) return;
    if (fdi_left_at == 0) late = -1;
    else begin
      late = $rtoi((rdi_failed_at - fdi_left_at) / clock_period);
      if (rdi_failed_at == fdi_left_at)
        situation_log::note({"failed_as_fdi_left_behind_", holder.name()});
    end
    fail_at[holder] -= late;
    if (fail_at[holder] < 0) fail_at[holder] = 0;
    if (fail_at[holder] > LATEST) fail_at[holder] = LATEST;
  endfunction
endclass
