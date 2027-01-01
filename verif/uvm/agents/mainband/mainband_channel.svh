// Wires from one die to the other
class mainband_channel extends uvm_subscriber #(mainband_slice);
  channel_faults faults;

  uvm_analysis_port #(mainband_slice) far_port;

  // Copy of the transmitted slice on the Lanes where it arrives. Errors are
  // injected into the slice later, so a subscriber has to finish with it in the
  // same time step
  uvm_analysis_port #(mainband_slice) unspoiled_port;

  // Set only by tests that need the count
  wrong_ui_count wrong_ui;

  // UI of Valid to invert in a single frame, and the number of frames before it
  local bit [GROUP_UI-1:0] wrong_valid;
  local int unsigned frames_before;

  // Errors go into the first group without a frame after those frames
  local bit strikes_gap;

  // Remaining UI of the current frame
  local int unsigned frame_left;
  local bit was_valid;

  `uvm_component_utils(mainband_channel)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    far_port = new("far_port", this);
    unspoiled_port = new("unspoiled_port", this);
    faults = channel_faults::type_id::create("faults");
  endfunction

  function void break_frame(bit [GROUP_UI-1:0] wrong_ui, int unsigned skipped);
    wrong_valid = wrong_ui;
    frames_before = skipped;
    strikes_gap = 0;
  endfunction

  function void break_gap(bit [GROUP_UI-1:0] wrong_ui, int unsigned skipped);
    break_frame(wrong_ui, skipped);
    strikes_gap = 1;
  endfunction

  virtual function void write(mainband_slice t);
    mainband_slice slice = t.copy_shape();
    slice.drives.data = across(t.drives.data);
    slice.sent_valid = new[t.levels.size()];
    foreach (slice.levels[ui]) begin
      slice.levels[ui].data = across(t.levels[ui].data);
      slice.sent_valid[ui] = t.levels[ui].valid && t.drives.valid;
    end
    unspoiled_port.write(slice);
    if (faults.spoiled_at(slice.rate) != 0) spoil(slice);
    strike_counted(slice, t);
    if (wrong_valid != 0) break_valid(slice);
    far_port.write(slice);
  endfunction

  local function lane_set_t across(lane_set_t lanes);
    return faults.is_reversed ? reverse_lanes(lanes, faults.module_lanes) :
                                lanes;
  endfunction

  local function void spoil(mainband_slice slice);
    foreach (slice.levels[ui]) begin
      lane_levels_s noise = lane_levels_s'($urandom());
      slice.levels[ui] = slice.levels[ui] & ~faults.broken |
                         noise & faults.broken;
      slice.levels[ui] = slice.levels[ui] & ~faults.stuck_low |
                         faults.stuck_high;
    end
  endfunction

  local function void break_valid(mainband_slice slice);
    bit has_frame = 0;
    foreach (slice.levels[ui]) has_frame |= slice.levels[ui].valid;
    if (has_frame && frames_before > 0) begin
      frames_before--;
      return;
    end
    if (frames_before > 0 || has_frame == strikes_gap) return;
    foreach (slice.levels[ui]) slice.levels[ui].valid ^= wrong_valid[ui];
    wrong_valid = 0;
  endfunction

  // Transmitted frames determine which UI belong to the pattern
  local function void strike_counted(mainband_slice slice, mainband_slice sent);
    foreach (sent.levels[ui]) begin
      if (sent.levels[ui].valid && !was_valid) frame_left = GROUP_UI;
      was_valid = sent.levels[ui].valid;
      if (frame_left == 0) begin
        slice.levels[ui].valid ^= sent.is_before_start ?
                                  faults.counted.changes_leading_ui(ui) :
                                  faults.counted.strikes_idle();
        continue;
      end
      frame_left--;
      slice.levels[ui].data ^= faults.counted.take_ui();
      slice.levels[ui].valid ^= faults.counted.is_valid_wrong;
      if (wrong_ui != null)
        wrong_ui.take_ui((slice.levels[ui].data ^ across(sent.levels[ui].data))
                         & slice.drives.data,
                         sent.start + ui * sent.unit_interval(),
                         sent.unit_interval());
    end
  endfunction
endclass
