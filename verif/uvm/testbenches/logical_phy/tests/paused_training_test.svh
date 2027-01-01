// Software pauses the training at one of the two required positions. The pause
// lasts longer than the time limit of a state, and then software resumes the
// training, or the remote does with its next message
class paused_training_test extends link_up_test;
  localparam int unsigned PLACES = 2;
  localparam int unsigned SHORT_TIMEOUT = 32000;
  localparam int unsigned SHORTEST_PAUSE = 2 * SHORT_TIMEOUT;
  localparam realtime LONGEST_WAIT = 100us;

  // In some seeds software writes the bit before the pause. Only a rise "when
  // training has paused" is a trigger, so the pause has to last regardless
  localparam int unsigned SEEDS_PER_EARLY = 3;
  localparam int unsigned EARLY_GAP_MOST = 200;
  local bit is_early;
  local int unsigned early_writes;

  // Write during the first cycles of the pause ends it
  local bit has_met_pause;

  `uvm_component_utils(paused_training_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Software of the remote pauses the training at the same position
  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.remote.is_paused = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    int unsigned seed = $get_initial_random_seed();
    bit by_register = seed / PLACES % 2;
    control_vif.pause_place = 3'(1 + seed % PLACES);
    cfg.remote.pauses_in_training = seed % PLACES;
    testbench_clock_vif.apply_reset();
    is_early = seed / PLACES / 2 % SEEDS_PER_EARLY == 2;
    if (is_early) write_resume();
    start_training();
    if (is_early)
      fork
        write_early();
      join_none
    fork
      bring_up_link();
      end_pause(by_register);
    join
    exchange_data();
  endtask

  local task write_early();
    while (control_vif.is_paused !== 1) begin
      write_resume();
      repeat ($urandom_range(EARLY_GAP_MOST, 1)) @(control_vif.cb);
    end
    `uvm_info("early_resume", $sformatf("%0d writes, the last one in %s",
        early_writes, has_met_pause ? "the pause" : "the training"), UVM_LOW)
  endtask

  // Bit is 1 for one cycle, as with a write from a bus
  local task write_resume();
    @(control_vif.cb);
    if (control_vif.is_paused === 1) return;
    control_vif.cb.writes_resume <= 1;
    @(control_vif.cb);
    control_vif.cb.writes_resume <= 0;
    has_met_pause = control_vif.cb.is_paused === 1;
    early_writes++;
  endtask

  local task end_pause(bit by_register);
    fork
      begin
        fork
          wait (control_vif.is_paused === 1);
          #(LONGEST_WAIT);
        join_any
        disable fork;
      end
    join
    if (control_vif.is_paused !== 1) begin
      `uvm_error("pause_never_reached", "expected a pause, actual none")
      cfg.remote.is_paused = 0;
      return;
    end
    if (is_early) repeat (2) @(control_vif.cb);
    if (has_met_pause) begin
      cfg.remote.is_paused = 0;
      return;
    end
    repeat ($urandom_range(2 * SHORTEST_PAUSE, SHORTEST_PAUSE)) @(control_vif.cb);
    if (control_vif.is_paused !== 1)
      `uvm_error("pause_held_until_resume", "expected the pause to last, actual over")
    if (by_register) begin
      have_it_resume();

      // Message of the remote would end the pause as well
      wait_for_end();
    end
    cfg.remote.is_paused = 0;
  endtask

  local task wait_for_end();
    fork
      begin
        fork
          wait (control_vif.is_paused !== 1);
          #(LONGEST_WAIT);
        join_any
        disable fork;
      end
    join
  endtask

  local task have_it_resume();
    @(control_vif.cb);
    control_vif.cb.writes_resume <= 1;
    @(control_vif.cb);
    control_vif.cb.writes_resume <= 0;
  endtask
endclass
