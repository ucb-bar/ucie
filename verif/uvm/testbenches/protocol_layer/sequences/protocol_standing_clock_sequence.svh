// Transmit clock stops at the end of Active while a word is offered. In
// LinkReset and Disabled the spec allows a PHY to gate the clock. In Retrain
// this is the PHY's pause for a new rate or phase, which goes beyond the spec
// and ends before Retrain does. The test has already allowed the clock to stop.
class protocol_standing_clock_sequence extends protocol_base_sequence;
  localparam int unsigned TRIES_MOST = 40;

  // Long enough for a word to reach the pins
  localparam int unsigned STANDS_CLOCKS = 12;

  // Long enough for the clock to count as stopped. The Adapter restarts the
  // clock after some time, as the state may change to Reset.
  localparam int unsigned SHORT_CLOCKS = 4;

  // Clock also stops in LinkError, which no PHY may do. The offer then
  // remains until Reset.
  bit rests_anywhere;

  `uvm_object_utils(protocol_standing_clock_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    layer_config usual;
    protocol_user_config user = p_sequencer.cfg.m_protocol_user_agent_cfg;
    int unsigned usual_percent = user.flush_percent;
    random_delay usual_gap;
    int unsigned gap = int'(STANDS_CLOCKS * p_sequencer.cfg.transmit_period /
                            p_sequencer.cfg.clock_period);
    if (!$cast(usual, adapter.clone())) `uvm_fatal("clone", "adapter")
    if (!$cast(usual_gap, user.gap_delay.clone()))
      `uvm_fatal("clone", "gap")
    user.flush_percent = 0;
    user.gap_delay.set_range(0, 0);
    adapter.ends_itself_percent = 0;
    adapter.linkreset_ends_itself_percent = 0;
    adapter.carry_on_percent = 0;
    adapter.transition_delay.set_range(0, 0);
    adapter.training_delay.set_range(0, 0);

    // Clock can only stop immediately if the stall ends before the change
    // of state, and the block needs a few edges of it for the next offer
    adapter.early_release_percent = 100;
    adapter.early_release_gap.set_range(0, gap);
    settle();
    if (rests_anywhere) go_through_linkerror();
    settle();
    for (int unsigned i = 0; i < TRIES_MOST; i++) begin
      if (has_stood_in(StatusLinkReset) && has_stood_in(StatusDisabled))
        break;
      go_down();
    end
    for (int unsigned i = 0; i < TRIES_MOST; i++) begin
      if (has_stood_in(StatusRetrain)) break;
      retrain();
    end
    adapter.copy(usual);
    user.flush_percent = usual_percent;
    user.gap_delay.copy(usual_gap);
    settle();
  endtask

  local function bit has_stood_in(state_status_e status);
    return p_sequencer.scenes.has_stood_in(status);
  endfunction

  // Training would restart the clock in Reset
  local task go_through_linkerror();
    p_sequencer.fdi_sequencer.cfg.ready_percent = 0;
    fork
      send_words(1);
      begin
        stand(STANDS_CLOCKS);
        set_request(UserRequestActive, 0);
        p_sequencer.permission.obeys_when_absent = 1;
        p_sequencer.permission.shows_presence = 0;
        p_sequencer.fdi_sequencer.cfg.early_training_percent = 0;
        p_sequencer.fdi_sequencer.cfg.holds_start = 1;
        visit(StatusLinkError, STANDS_CLOCKS);
        visit(StatusReset, STANDS_CLOCKS);
        p_sequencer.permission.obeys_when_absent = 0;
        p_sequencer.permission.shows_presence = 1;
        p_sequencer.fdi_sequencer.cfg.holds_start = 0;
        p_sequencer.fdi_sequencer.cfg.ready_percent = 100;
        set_request(UserRequestActive, 1);
      end
    join
  endtask

  local task visit(state_status_e status, int unsigned clocks);
    command_adapter(status);
    wait_for_status(status);
    stand(clocks);
  endtask

  // User always has a word, so one is offered again after the stall. The
  // return leads through LinkError, where the clock runs again and the offer
  // ends.
  local task go_down();
    bit is_there = 0;
    fork
      while (!is_there) send_words(1);
      begin
        stand(STANDS_CLOCKS);
        set_request(UserRequestActive, 0);
        p_sequencer.permission.obeys_when_absent = 1;
        command_adapter(StatusLinkReset);
        wait_for_status(StatusLinkReset);
        is_there = 1;
        stand(SHORT_CLOCKS);
        visit(StatusDisabled, SHORT_CLOCKS);
        command_adapter(StatusLinkError);
        wait_for_status(StatusLinkError);
        p_sequencer.permission.obeys_when_absent = 0;
        set_request(UserRequestActive, 1);
        wait_for_status(StatusActive);
      end
    join
  endtask

  local task retrain();
    bit is_there = 0;
    fork
      while (!is_there) send_words(1);
      begin
        stand(STANDS_CLOCKS);
        p_sequencer.permission.set_entry(StatusActive, 0);
        command_adapter(StatusRetrain);
        wait_for_status(StatusRetrain);
        is_there = 1;
        stand(SHORT_CLOCKS);
        p_sequencer.permission.set_entry(StatusActive, 1);
        wait_for_status(StatusActive);
      end
    join
  endtask

  local task stand(int unsigned clocks);
    #(clocks * p_sequencer.cfg.transmit_period);
  endtask
endclass
