// Drives the remote's Lanes and its forwarded clock in units of one group. The
// clock starts with a burst, continues for the postamble and then parks
class remote_transmitter extends uvm_component;
  remote_choices choices;
  remote_link_status status;

  uvm_analysis_port #(mainband_slice) bump_port;

  // Bytes of one group by logical Lane, or no data for an idle group
  typedef struct {
    bit [DATA_LANES-1:0][GROUP_UI-1:0] bytes;
    bit                                has_data;
  } planned_group_s;

  local lane_drives_s drives;
  local training_pattern pattern;
  local event pattern_ended;

  // UI of the pattern including the group in transmission, and the time at
  // which that group is complete
  local int unsigned pattern_ui;
  local realtime group_ends;
  local bit has_pending_leading_ui;
  local planned_group_s planned[$];
  local lane_scrambler scrambler;
  local bit is_clock_free;
  local bit sends_track;

  // In ACTIVE the level of Track changes from one pattern to the next
  local bit idles_track_high;
  local bit parks_by_turns;
  local bit is_parked_high;
  local bit next_park_is_high;
  local int unsigned groups_to_run;

  // Additional clock groups for a PHY that holds words until more clock arrives
  int unsigned groups_to_drain;
  local lane_set_t idle_data;

  // Set by every change of a Lane, so that the change is driven even without a
  // clock
  local bit has_news;
  local event changed;
  local realtime next_start;

  `uvm_component_utils(remote_transmitter)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bump_port = new("bump_port", this);
    scrambler = lane_scrambler::type_id::create("scrambler");
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      if (!is_busy()) begin
        while (!is_busy()) @(changed);
        align_to_grid();
      end
      next_start = $realtime + group_time();
      bump_port.write(next_slice());
      #(next_start - $realtime);
    end
  endtask

  function bit is_sending_pattern();
    return pattern != null;
  endfunction

  // UI of the pattern that have been sent to the bumps, in whole groups
  function int unsigned pattern_ui_out();
    if ($realtime >= group_ends) return pattern_ui;
    return pattern_ui - GROUP_UI;
  endfunction

  // Called before a wait for the UI of the next pattern
  function void forget_pattern_ui();
    pattern_ui = 0;
  endfunction

  task wait_for_pattern_ui(int unsigned ui);
    wait (pattern_ui >= ui);
    if (group_ends > $realtime) #(group_ends - $realtime);
  endtask

  function bit is_busy();
    return has_news || has_work() || is_clock_free || groups_to_run > 0;
  endfunction

  local function bit has_work();
    return pattern != null || planned.size() > 0;
  endfunction

  function realtime group_time();
    return GROUP_UI * unit_interval_of(status.rate);
  endfunction

  // Idle time is a whole number of groups
  local task align_to_grid();
    if ($realtime > next_start)
      next_start +=
          $ceil(($realtime - next_start) / group_time()) * group_time();
    if (next_start > $realtime) #(next_start - $realtime);
  endtask

  // State selects the Lanes to drive. Data Lanes outside of the active
  // width are released
  function void drive(bit data, bit valid, bit clock, bit track);
    lane_drives_s wanted;
    wanted.data = data ? physical_lanes(lanes_of(status.transmit_map)) : '0;
    wanted.valid = valid;
    wanted.clock = clock;
    wanted.track = track;
    if (wanted != drives) note_change();
    drives = wanted;
  endfunction

  local function void note_change();
    has_news = 1;
    -> changed;
  endfunction

  function void run_clock_free(bit is_free);
    if (is_clock_free && !is_free) groups_to_run = postamble_length();
    is_clock_free = is_free;
    status.is_clock_running_free = is_free;
    note_change();
  endfunction

  function void send_track(bit is_on);
    if (sends_track && !is_on && parks_by_turns)
      idles_track_high = !idles_track_high;
    sends_track = is_on;
    note_change();
  endfunction

  function bit is_sending_track();
    return sends_track;
  endfunction

  // Returns when the last UI is on the bumps
  task send_pattern(pattern_settings settings);
    if (choices.pattern_delay.maximum > 0)
      #(choices.pattern_delay.draw() * 1ns);
    pattern = training_pattern::make(settings);
    pattern_ui = 0;
    has_pending_leading_ui = choices.shows_leading_ui && is_clock_free;
    note_change();
    @(pattern_ended);
  endtask

  // Returns when the last planned group is on the bumps
  task wait_until_sent();
    wait (pattern == null && planned.size() == 0);
    if (next_start > $realtime) #(next_start - $realtime);
  endtask

  // Returns when the clock is parked again
  task wait_until_parked();
    wait (pattern == null && planned.size() == 0 && groups_to_run == 0);
    if (next_start > $realtime) #(next_start - $realtime);
  endtask

  // All outputs stop immediately, for example after an error
  function void stop_responding();
    pattern = null;
    has_pending_leading_ui = 0;
    planned.delete();
    groups_to_run = 0;
    is_clock_free = 0;
    status.is_clock_running_free = 0;
    sends_track = 0;
    idles_track_high = 0;
    parks_by_turns = 0;
    is_parked_high = 0;
    idle_data = '0;
    drive(0, 0, 0, 0);
  endfunction

  function void restart_scrambler();
    scrambler.restart();
  endfunction

  // Between transfers in ACTIVE the clock parks high and low in alternation.
  // Outside ACTIVE every Lane is low while idle
  function void park_by_turns(bit is_on);
    if (is_on && !parks_by_turns) next_park_is_high = choices.parks_high_first;
    parks_by_turns = is_on;
    if (is_on) return;
    idles_track_high = 0;
    is_parked_high = 0;
    idle_data = '0;
    note_change();
  endfunction

  function void plan_group(planned_group_s group);
    planned.push_back(group);
    note_change();
  endfunction

  function int unsigned count_planned();
    return planned.size();
  endfunction

  function int unsigned postamble_length();
    return postamble_groups(status.sends_quarter_rate()) +
           choices.extra_postamble_groups + groups_to_drain;
  endfunction

  local function lane_set_t physical_lanes(lane_set_t logical);
    return status.is_reversed ? reverse_lanes(logical, status.module_lanes())
                              : logical;
  endfunction

  local function mainband_slice next_slice();
    mainband_slice slice = mainband_slice::type_id::create("slice");
    slice.start = $realtime;
    slice.rate = status.rate;
    slice.drives = drives;
    slice.levels = new[GROUP_UI];
    has_news = 0;
    if ((has_work() || is_clock_free) && is_parked_high) lower_clock(slice);
    else if (pattern != null && has_pending_leading_ui) begin
      fill_idle(slice);
      slice.is_before_start = 1;
      has_pending_leading_ui = 0;
    end else if (pattern != null) fill_from_pattern(slice);
    else if (planned.size() > 0) fill_from_plan(slice);
    else fill_idle(slice);
    if (sends_track) add_track(slice);
    else if (idles_track_high)
      foreach (slice.levels[ui]) slice.levels[ui].track = 1;
    return slice;
  endfunction

  // Track has the phase of TCKP
  local function void add_track(mainband_slice slice);
    foreach (slice.levels[ui]) begin
      bit [1:0] clock = running_clock(ui, status.sends_quarter_rate());
      slice.levels[ui].track = clock[1];
    end
  endfunction

  // Clock that parked high has to be low for some time before it restarts
  local function void lower_clock(mainband_slice slice);
    foreach (slice.levels[ui]) begin
      slice.levels[ui].data = idle_data;
      set_clock(slice, ui, parked_clock(ui + choices.clock_low_ui < GROUP_UI,
                                        status.sends_quarter_rate()));
    end
    is_parked_high = 0;
  endfunction

  local function void set_clock(mainband_slice slice, int unsigned ui,
                                bit [1:0] clock);
    {slice.levels[ui].clock_p, slice.levels[ui].clock_n} = clock;
  endfunction

  local function void fill_from_pattern(mainband_slice slice);
    bit has_local_clock = pattern.settings.kind == PatternKindClockRepair;
    foreach (slice.levels[ui]) begin
      slice.levels[ui] = pattern.next_levels();
      slice.levels[ui].data = physical_lanes(slice.levels[ui].data);
      if (!has_local_clock)
        set_clock(slice, ui, running_clock(ui, status.sends_quarter_rate()));
      else if (choices.repeats_phase_on_n)
        slice.levels[ui].clock_n = slice.levels[ui].clock_p;
    end
    pattern_ui += GROUP_UI;
    group_ends = $realtime + group_time();
    groups_to_run = has_local_clock ? 0 : postamble_length();
    if (!pattern.is_finished()) return;
    pattern = null;

    // Lanes return to their idle levels
    has_news = 1;
    announce_end(group_time());
  endfunction

  local function void announce_end(realtime delay);
    fork
      begin
        #(delay);
        uvm_wait_for_nba_region();
        -> pattern_ended;
      end
    join_none
  endfunction

  local function void fill_from_plan(mainband_slice slice);
    planned_group_s group = planned.pop_front();
    if (!group.has_data) begin
      fill_idle(slice);
      return;
    end
    foreach (slice.levels[ui]) begin
      lane_set_t logical = scrambler.next_levels();
      foreach (logical[lane])
        logical[lane] = logical[lane] ^ group.bytes[lane][ui];
      logical &= lanes_of(status.transmit_map);
      slice.levels[ui].data = physical_lanes(logical);
      slice.levels[ui].valid = VALID_FRAME[ui];
      set_clock(slice, ui, running_clock(ui, status.sends_quarter_rate()));
    end
    idle_data = slice.levels[GROUP_UI-1].data;
    groups_to_run = postamble_length();
  endfunction

  local function void fill_idle(mainband_slice slice);
    bit is_quarter = status.sends_quarter_rate();
    bit is_running = is_clock_free || groups_to_run > 0;
    bit ends_run = !is_clock_free && groups_to_run == 1;
    if (ends_run) choose_park();
    foreach (slice.levels[ui]) begin
      if (parks_by_turns && choices.toggles_idle_lanes)
        idle_data = lane_set_t'($urandom());
      slice.levels[ui].data = idle_data & drives.data;
      set_clock(slice, ui, is_running ? running_clock(ui, is_quarter) :
                           parked_clock(is_parked_high, is_quarter));
    end
    if (ends_run && is_parked_high) hold_last_fall(slice);
    if (groups_to_run > 0) groups_to_run--;
  endfunction

  local function void choose_park();
    is_parked_high = parks_by_turns && next_park_is_high;
    if (parks_by_turns) next_park_is_high = !next_park_is_high;
    has_news = 1;
  endfunction

  // For a high park each clock Lane stays high after its last rise, so its last
  // edge occurs with the low clock before the next burst
  local function void hold_last_fall(mainband_slice slice);
    int last = GROUP_UI - 1;
    for (int ui = last; ui > 0 && !slice.levels[ui].clock_p; ui--)
      slice.levels[ui].clock_p = 1;
    if (!status.sends_quarter_rate()) slice.levels[last].clock_n = 0;
    else
      for (int ui = last; ui > 0 && !slice.levels[ui].clock_n; ui--)
        slice.levels[ui].clock_n = 1;
  endfunction
endclass
