// Samples the Lanes with the remote's clock, or with the local clock where the
// controller requests it. Words are delivered by the rules of the controller's
// interface
class phy_receiver extends uvm_subscriber #(mainband_slice);
  phy_model_config cfg;
  virtual word_port_if word_port_vif;

  // Publishes the disabled Receivers for each sampled UI
  uvm_analysis_port #(noisy_receivers_s) noise_port;

  // Word settles before the edge that takes it. The last word of a burst
  // may follow the previous one after a single group, and the pulse has to fit
  // in between
  localparam realtime SETUP_TIME = 5ps;
  localparam realtime HIGH_TIME = 100ps;

  // Local clock samples up to one word in the past, and a slice may be a
  // whole word
  localparam int unsigned SLICES_KEPT = 3 * GROUPS_PER_WORD;

  local mailbox #(mainband_slice) incoming;
  local mainband_slice recent[$];
  local clocked_sampler sampler;
  local lane_levels_s held[$];

  // Complete words that the PHY withholds
  typedef lane_levels_s word_t[WORD_UI];
  local word_t kept[$];

  // Valid in the last two delivered words, with the newest UI at the left
  local bit [2*WORD_UI-1:0] last_valid_out;

  // With fewer high UI than 3 of 8 a word is idle for the controller
  localparam int unsigned HIGH_UI_LEAST = WORD_UI * 3 / 8;

  // Detects the clock repair pattern, which no forwarded clock can sample
  local clock_repair_front_end clock_repair;

  // Number of UI since the remote last sent Valid high, and whether a burst has
  // started
  local int unsigned ui_since_valid;
  local bit is_in_burst;

  // Same count based on the transmitted UI and not on the received ones
  local int unsigned ui_since_sent;
  local int unsigned high_ui_sent;
  local bit is_in_pattern;

  // No postamble is this long, so a clock that ran this long is free-running.
  // The words then stay aligned and none is delivered early
  local bit clock_runs_on;
  localparam int unsigned LONGEST_POSTAMBLE = 128;

  // Number of words that were delivered before they were complete because the
  // clock was about to stop
  int unsigned words_cut_short;

  local receiver_enables enables;
  local bit runs_local_clock;

  `uvm_component_utils(phy_receiver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    incoming = new();
    noise_port = new("noise_port", this);
    sampler = clocked_sampler::type_id::create("sampler");
    enables = receiver_enables::type_id::create("enables");
    clock_repair = clock_repair_front_end::type_id::create("clock_repair");
  endfunction

  virtual function void write(mainband_slice t);
    void'(incoming.try_put(t));
    recent.push_back(t);
    if (recent.size() > SLICES_KEPT) void'(recent.pop_front());
  endfunction

  virtual task run_phase(uvm_phase phase);
    restart_grid();
    enables.word_port_vif = word_port_vif;
    fork
      forever sample_slice();
      forever sample_with_local_clock();
      forever follow_switch();
      forever sample_from_switch();
      enables.follow();
      forever begin
        @(negedge word_port_vif.uses_local_clock or word_port_vif.rate);
        restart_grid();
      end
    join
  endtask

  // Divider of the word clock may have any phase when the clock restarts
  local function void restart_grid();
    int unsigned place = $urandom_range(WORD_UI - 1);
    if (cfg.start_place != phy_model_config::ANY_PLACE)
      place = cfg.start_place;
    held.delete();
    kept.delete();
    repeat (place) held.push_back('0);
    ui_since_valid = 0;
    is_in_burst = 0;
    ui_since_sent = 0;
    high_ui_sent = 0;
    is_in_pattern = 0;
  endfunction

  local task sample_slice();
    mainband_slice slice;
    incoming.get(slice);
    sampler.is_quarter_rate = cfg.requests_quarter_rate &&
                              may_run_quarter_rate(slice.rate);
    foreach (slice.levels[ui]) begin
      lane_levels_s seen = slice.read_levels(ui);
      int unsigned samples = sampler.count_samples(seen, slice.drives.clock);
      int unsigned ready;
      if (samples == 0) clock_runs_on = 0;
      if (samples == 0 || uses_local_clock() ||
          !enables.clock_ready(cfg.wake_time * 1ns)) continue;
      repeat (samples) take(seen, slice.sent_valid[ui]);
      ready = count_ready_ui();
      if (ready == 0) begin
        note_words_inside();
        continue;
      end
      wait_until(slice.start + (ui + 0.5) * slice.unit_interval());
      if (ready < WORD_UI) begin
        words_cut_short++;
        counted_errors::is_word_cut = 1;
      end
      hand_over(ready);
      note_words_inside();
    end
  endtask

  // Number of words with a UI of the pattern that aren't delivered yet. The
  // last frame ends half a frame after the last high UI that the remote sent. A
  // false high UI isn't part of the frame. A frame cut short isn't compared, so
  // the pattern ends ahead of it
  local function void note_words_inside();
    int unsigned inside_ui = count_ui_inside();
    int unsigned behind = 0;
    if (high_ui_sent < GROUP_UI / 2) behind = ui_since_sent + high_ui_sent;
    else if (ui_since_sent >= GROUP_UI / 2)
      behind = ui_since_sent - GROUP_UI / 2;
    counted_errors::ui_inside =
        !is_in_pattern || inside_ui <= behind ? 0 : inside_ui - behind;
    counted_errors::words_inside =
        (counted_errors::ui_inside + WORD_UI - 1) / WORD_UI;
  endfunction

  local function int unsigned count_ui_inside();
    return held.size() + kept.size() * WORD_UI;
  endfunction

  function bit is_last_word_idle();
    return $countones(last_valid_out[WORD_UI+:WORD_UI]) < HIGH_UI_LEAST;
  endfunction

  // True if the PHY holds words that contain a false start. This is a UI with
  // at most one error in the preceding group, the frame and the following UI
  function bit has_start_inside();
    bit levels[$];
    if (kept.size() == 0) return 0;
    foreach (last_valid_out[ui]) levels.push_front(last_valid_out[ui]);
    foreach (kept[i]) foreach (kept[i][ui]) levels.push_back(kept[i][ui].valid);
    foreach (held[i]) levels.push_back(held[i].valid);
    for (int first = 2 * WORD_UI; first < levels.size(); first++) begin
      int unsigned wrong = 0;
      for (int ui = 0; ui <= 2 * GROUP_UI; ui++) begin
        int place = first - int'(GROUP_UI) + ui;
        bit level = place < levels.size() ? levels[place] : 0;
        bit is_high = ui inside {[GROUP_UI:GROUP_UI*3/2-1], 2 * GROUP_UI};
        wrong += 32'(level != is_high);
      end
      if (wrong <= 1) return 1;
    end
    return 0;
  endfunction

  // Outside of the tests no word remains in the PHY. Returns the number of UI
  // with Valid high in the flushed words
  function int unsigned drop_words();
    drop_words = 0;
    foreach (kept[i]) foreach (kept[i][ui])
      drop_words += 32'(kept[i][ui].valid);
    kept.delete();
  endfunction

  local task wait_until(realtime moment);
    if (moment > $realtime) #(moment - $realtime);
  endtask

  // Remote stops its clock based on the Valid it sent. Errors of the
  // channel don't change this
  local function void take(lane_levels_s seen, bit is_valid_sent);
    bit is_high = cfg.ends_at_last_high ? seen.valid : is_valid_sent;
    lane_levels_s sampled = with_disabled_lanes(seen);
    if (follows_script(seen))
      sampled.valid = cfg.valid_script.next_level(held.size());
    if (cfg.front != null && cfg.front.is_armed && is_high) begin
      // With a clock that continued, Valid was driven low for all of these UI
      if (clock_runs_on) cfg.front.is_armed = 0;
      else cfg.front.replace(held);
    end
    held.push_back(sampled);
    if (is_high) begin
      ui_since_valid = 0;
      is_in_burst = 1;
    end else ui_since_valid++;
    if (is_valid_sent) begin
      high_ui_sent = ui_since_sent == 0 ? high_ui_sent + 1 : 1;
      ui_since_sent = 0;
      is_in_pattern = 1;
    end else ui_since_sent++;
    if (ui_since_valid > LONGEST_POSTAMBLE) clock_runs_on = 1;
  endfunction

  // Script starts with the first UI of the remote's pattern
  local function bit follows_script(lane_levels_s seen);
    if (cfg.valid_script == null) return 0;
    if (seen.valid) cfg.valid_script.start();
    return cfg.valid_script.is_followed;
  endfunction

  // Output of a disabled Receiver is undefined
  local function lane_levels_s with_disabled_lanes(lane_levels_s seen);
    lane_set_t noise = lane_set_t'($urandom());
    realtime wake_time = cfg.wake_time * 1ns;
    lane_set_t good = enables.data_ready(wake_time);
    noisy_receivers_s receivers_with_noise;
    receivers_with_noise.data = good != '1;
    receivers_with_noise.valid = !enables.valid_ready(wake_time);
    receivers_with_noise.track = !enables.track_ready(wake_time);
    noise_port.write(receivers_with_noise);
    if (!enables.clock_ready(wake_time))
      {seen.clock_p, seen.clock_n} = 2'($urandom_range(3));
    seen.data = seen.data & good | noise & ~good;
    if (receivers_with_noise.valid) seen.valid = $urandom_range(1);
    if (receivers_with_noise.track) seen.track = $urandom_range(1);
    return seen;
  endfunction

  // Number of UI to deliver now, or 0. With a clock that may stop, whole groups
  // are delivered early after a burst until the next one begins
  local function int unsigned count_ready_ui();
    int unsigned after_frame = cfg.end_low_ui - GROUP_UI / 2;
    if (held.size() >= WORD_UI) return WORD_UI;
    if (cfg.words_held_now() != 0) return 0;
    if (clock_runs_on || !is_in_burst || ui_since_valid < cfg.end_low_ui)
      return 0;
    if (cfg.ends_at_last_high) begin
      is_in_burst = 0;
      if (held.size() <= after_frame) return 0;
    end
    return held.size() / GROUP_UI * GROUP_UI;
  endfunction

  local function void hand_over(int unsigned ui_count);
    word_t word;
    foreach (word[ui]) word[ui] = ui < ui_count ? held.pop_front() : '0;
    kept.push_back(word);

    // Partial word also counts as a word here
    if (kept.size() >= cfg.words_held_now()) drive_word(kept.pop_front());
  endfunction

  local function void drive_word(word_t word);
    foreach (word[ui]) begin
      last_valid_out = {word[ui].valid, last_valid_out[2*WORD_UI-1:1]};
      foreach (word[ui].data[lane])
        word_port_vif.receive_data[lane][ui] = word[ui].data[lane];
      word_port_vif.receive_valid[ui] = word[ui].valid;
      word_port_vif.receive_track[ui] = word[ui].track;
      word_port_vif.receive_clock_p[ui] = word[ui].clock_p;
      word_port_vif.receive_clock_n[ui] = word[ui].clock_n;
    end
    fork
      begin
        #SETUP_TIME word_port_vif.receive_clock = 1;
        #HIGH_TIME word_port_vif.receive_clock = 0;
      end
    join_none
  endfunction

  // Clock Lanes are read as data here, so the remote's clock can't sample
  // them
  local task sample_with_local_clock();
    @(posedge word_port_vif.transmit_clock);
    if (cfg.local_clock_delay != phy_model_config::WITH_TRANSMITTER) return;
    if (word_port_vif.uses_local_clock) sample_local_word();
    else clock_repair.restart();
  endtask

  // With its own delay the local clock starts at any phase relative to the
  // controller's clock
  local task follow_switch();
    wait (word_port_vif.requests_local_clock === 1);
    if (cfg.local_clock_delay > 0) #(cfg.local_clock_delay * 1ps);
    runs_local_clock = 1;

    // Reset of the controller withdraws the request
    wait (word_port_vif.uses_local_clock === 1 || word_port_vif.requests_local_clock === 0);
    wait (word_port_vif.uses_local_clock === 0);
    runs_local_clock = 0;
    wait (word_port_vif.requests_local_clock === 0);
  endtask

  local task sample_from_switch();
    wait (runs_local_clock &&
          cfg.local_clock_delay != phy_model_config::WITH_TRANSMITTER);
    clock_repair.restart();
    while (runs_local_clock) begin
      sample_local_word();
      #(WORD_UI * unit_interval_of(data_rate_e'(word_port_vif.rate)));
    end
  endtask

  local function bit uses_local_clock();
    return cfg.local_clock_delay == phy_model_config::WITH_TRANSMITTER ?
        word_port_vif.uses_local_clock : runs_local_clock;
  endfunction

  local function void sample_local_word();
    lane_levels_s word[WORD_UI];
    realtime unit = unit_interval_of(data_rate_e'(word_port_vif.rate));
    foreach (word[ui])
      word[ui] = with_disabled_lanes(levels_at(
          $realtime - (WORD_UI - ui) * unit +
          cfg.local_clock_phase * unit / phy_model_config::PHASE_STEPS));
    clock_repair.process(word, cfg.clock_script);
    drive_word(word);
  endfunction

  local function lane_levels_s levels_at(realtime moment);
    mainband_slice slice;
    int unsigned ui;
    for (int i = recent.size() - 1; i >= 0; i--)
      if (recent[i].start <= moment) begin
        slice = recent[i];
        break;
      end
    if (slice == null) return lane_levels_s'($urandom());
    ui = $floor((moment - slice.start) / slice.unit_interval());

    // Lanes hold their last level until they are driven again
    if (ui >= slice.levels.size()) ui = slice.levels.size() - 1;
    return slice.read_levels(ui);
  endfunction
endclass
