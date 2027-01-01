// Remote's Receiver in training. It compares the pattern with the settings
// of the requested test, and samples the clock Lanes directly where no clock is
// trained yet
class remote_receiver extends uvm_subscriber #(mainband_slice);
  remote_link_status status;

  pattern_judge judge;
  uvm_analysis_port #(pattern_judge) judged_port;
  uvm_analysis_port #(repair_pattern_detector) repair_port;

  // Clock edges and Track edges since the last read
  int unsigned clock_edges;
  int unsigned track_edges;

  local clocked_sampler sampler;
  local repair_pattern_detector detectors[3];
  local bit is_judging;
  local bit is_detecting;
  local bit last_track;

  // Clock Lanes in the order of the repair result
  localparam int unsigned CLOCK_P = 0;
  localparam int unsigned CLOCK_N = 1;
  localparam int unsigned TRACK = 2;

  `uvm_component_utils(remote_receiver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    judged_port = new("judged_port", this);
    repair_port = new("repair_port", this);
    judge = pattern_judge::type_id::create("judge");
    sampler = clocked_sampler::type_id::create("sampler");
    foreach (detectors[i])
      detectors[i] = repair_pattern_detector::type_id::create("detector");
    detectors[CLOCK_P].lane = "TCKP";
    detectors[CLOCK_N].lane = "TCKN";
    detectors[TRACK].lane = "Track";
  endfunction

  function void start_judging(pattern_settings settings, bit needs_iterations);
    judge.lanes = lanes_of(status.receive_map);
    judge.restart(settings, needs_iterations);
    is_judging = 1;
  endfunction

  // Design has finished its pattern, so the complete pattern has to be
  // received
  function void finish_judging();
    if (is_judging) judged_port.write(judge);
    stop_judging();
  endfunction

  function void stop_judging();
    is_judging = 0;
  endfunction

  function void start_detecting();
    foreach (detectors[i]) detectors[i].restart();
    is_detecting = 1;
  endfunction

  // Returns one bit each for Track, TCKN and TCKP
  function bit [2:0] stop_detecting();
    is_detecting = 0;
    foreach (detectors[i]) repair_port.write(detectors[i]);
    return {detectors[TRACK].is_detected(), detectors[CLOCK_N].is_detected(),
            detectors[CLOCK_P].is_detected()};
  endfunction

  function void count_edges_anew();
    clock_edges = 0;
    track_edges = 0;
  endfunction

  virtual function void write(mainband_slice t);
    sampler.is_quarter_rate = status.receives_quarter_rate();
    foreach (t.levels[ui]) begin
      lane_levels_s seen = t.read_levels(ui);
      if (is_detecting) detect(seen);
      if (seen.track != last_track) track_edges++;
      last_track = seen.track;
      repeat (sampler.count_samples(seen, t.drives.clock)) begin
        clock_edges++;
        if (is_judging) judge.take(seen);
      end
    end
  endfunction

  local function void detect(lane_levels_s seen);
    detectors[CLOCK_P].take(seen.clock_p);
    detectors[CLOCK_N].take(seen.clock_n);
    detectors[TRACK].take(seen.track);
  endfunction
endclass
