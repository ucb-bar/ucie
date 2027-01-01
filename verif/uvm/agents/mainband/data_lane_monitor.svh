// Converts the samples at the bumps of a Receiver in ACTIVE into bytes, for the
// design or the remote
class data_lane_monitor extends uvm_subscriber #(mainband_slice);
  uvm_analysis_port #(data_group) group_port;

  local bit is_on;
  local lane_map_e lane_map;
  local bit is_quarter_rate;
  local lane_scrambler scrambler;
  local clocked_sampler sampler;
  local lane_levels_s frame[$];
  local bit has_grid;

  `uvm_component_utils(data_lane_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    group_port = new("group_port", this);
    scrambler = lane_scrambler::type_id::create("scrambler");
    sampler = clocked_sampler::type_id::create("sampler");
  endfunction

  // First rise of Valid sets the frame boundaries for as long as the link
  // is up
  function void start_watching(lane_map_e lane_map, bit is_quarter_rate);
    this.lane_map = lane_map;
    sampler.is_quarter_rate = is_quarter_rate;
    scrambler.restart();
    frame.delete();
    has_grid = 0;
    is_on = 1;
  endfunction

  function void stop_watching();
    is_on = 0;
  endfunction

  virtual function void write(mainband_slice t);
    foreach (t.levels[ui]) begin
      lane_levels_s seen = t.read_levels(ui);
      repeat (sampler.count_samples(seen, t.drives.clock))
        if (is_on) take(seen);
    end
  endfunction

  local function void take(lane_levels_s seen);
    if (!has_grid && !seen.valid) return;
    has_grid = 1;
    frame.push_back(seen);
    if (frame.size() < GROUP_UI) return;
    finish_frame();
    frame.delete();
  endfunction

  local function void finish_frame();
    bit [GROUP_UI-1:0] valid;
    data_group group;
    lane_set_t lanes = lanes_of(lane_map);
    bit [DATA_LANES-1:0][GROUP_UI-1:0] bytes;
    foreach (frame[ui]) valid[ui] = frame[ui].valid;
    if (valid == 0) return;
    group = data_group::type_id::create("group");
    group.is_misframed = valid != VALID_FRAME;
    foreach (frame[ui]) begin
      lane_set_t plain = frame[ui].data ^ scrambler.next_levels();
      foreach (bytes[lane]) bytes[lane][ui] = plain[lane];
    end
    for (int unsigned lane = 0; lane < DATA_LANES; lane++)
      if (lanes[lane]) group.bytes.push_back(bytes[lane]);
    group_port.write(group);
  endfunction
endclass
