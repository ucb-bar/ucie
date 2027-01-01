// Creates every situation that random tests don't reach in each regression, and
// fails if one is missing. The transmit clock also pauses in Retrain. That is
// the PHY's pause for a new rate or phase, which goes beyond the spec.
class protocol_rare_scene_test extends protocol_base_test;
  // In ns, longer than any visit to Reset with an offer
  localparam int unsigned LATE_TRAINING = 500;

  `uvm_component_utils(protocol_rare_scene_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();

    // If the clock is always requested, no acknowledge can be late
    cfg.m_fdi_agent_cfg.holds_clock_request = 0;
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_rare_scene_sequence::type_id::create("stimulus");
  endfunction

  virtual task run_stimulus();
    state_status_e places[$] = '{StatusActive, StatusRetrain,
                                 StatusLinkReset, StatusDisabled,
                                 StatusLinkError};
    super.run_stimulus();
    places.shuffle();
    cfg.m_fdi_agent_cfg.withholds_wake = 1;
    clock_reset_vif.apply_reset();
    foreach (places[i]) visit(places[i]);
    visit(StatusActive, 1);
    if (cfg.has_separate_clocks()) stand_with_offer();
    stall_with_fast_clock();
    foreach (places[i]) check_visit(places[i]);
    if (!env.scenes.has_reset_in_stall())
      `uvm_error("scene_missed", "expected a reset in a stall, actual none")
  endtask

  // Clock is acknowledged in this state, followed by a reset in the same
  // state
  local task visit(state_status_e place, bit in_stall = 0);
    protocol_state_visit_sequence way =
        protocol_state_visit_sequence::type_id::create("way");
    way.place = place;
    way.in_stall = in_stall;
    fork
      way.start(env.virtual_sequencer);
      begin
        @(way.is_done);
        cfg.m_fdi_agent_cfg.withholds_wake = 1;
        clock_reset_vif.apply_reset();
      end
    join
  endtask

  // Called after the monitor has sampled the end of the last reset
  local function void check_visit(state_status_e place);
    if (!env.scenes.has_answered_wake_in(place))
      `uvm_error("scene_missed", {"expected a wake answered in ", place.name(),
                                  ", actual none"})
    if (!env.scenes.has_reset_in(place))
      `uvm_error("scene_missed", {"expected a reset in ", place.name(),
                                  ", actual none"})
  endfunction

  // With the minimum number of clock edges. The offer only remains until Reset
  // if LinkError has no clock.
  local task stand_with_offer();
    state_status_e places[$] = '{StatusRetrain, StatusLinkReset,
                                 StatusDisabled};
    protocol_standing_clock_sequence waits =
        protocol_standing_clock_sequence::type_id::create("waits");
    cfg.m_fdi_agent_cfg.withholds_wake = 0;
    stop_transmit_clock();
    if (transmit_habit == TransmitClockHabitStops) begin
      places = {places, StatusLinkError, StatusReset};
      waits.rests_anywhere = 1;

      // Reset has no clock either until its training starts
      transmit_start.delay.set_range(LATE_TRAINING, LATE_TRAINING);
    end
    waits.start(env.virtual_sequencer);
    foreach (places[i])
      if (!env.scenes.has_stood_in(places[i]))
        `uvm_error("scene_missed", {"expected an offer left standing in ",
                                    places[i].name(), ", actual none"})
  endtask

  // Time limits still follow the slower clock
  local task stall_with_fast_clock();
    protocol_rare_scene_sequence stalls =
        protocol_rare_scene_sequence::type_id::create("stalls");
    cfg.m_fdi_agent_cfg.withholds_wake = 0;
    env.virtual_sequencer.permission.set_entry(StatusActive, 1);
    if (cfg.has_separate_clocks()) begin
      crossing_skew_pkg::late_percent = 0;
      clock_reset_vif.separate_clocks(FASTEST_TRANSMIT / 2,
                                      cfg.receive_period / 2);
    end
    stalls.stalls_only = 1;
    stalls.start(env.virtual_sequencer);
  endtask
endclass
