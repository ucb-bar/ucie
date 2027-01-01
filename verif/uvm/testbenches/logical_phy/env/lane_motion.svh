// Time at which a Lane with a clock or with Track started to toggle, and time
// of its last edge
class lane_motion extends uvm_object;
  // Toggling Lane has an edge within this many UI in both clock modes
  localparam int unsigned STILL_UI_MOST = 2;

  // Last sampled word may be this many words old
  localparam int unsigned WORDS_LATE = 2;

  bit level;
  realtime runs_since;
  realtime moved_at;
  local realtime word_time;
  local realtime next_start;
  local int unsigned still_ui;

  `uvm_object_utils(lane_motion)

  function new(string name = "");
    super.new(name);
  endfunction

  // Undriven word interrupts the toggling
  function void start_word(mainband_slice t);
    if (t.start > next_start + t.unit_interval()) runs_since = t.start;
    next_start = t.end_time();
    word_time = next_start - t.start;
  endfunction

  function void take(bit next_level, realtime start, realtime unit);
    if (next_level != level) moved_at = start;
    still_ui = next_level == level ? still_ui + 1 : 0;
    level = next_level;
    if (still_ui >= STILL_UI_MOST) runs_since = start + unit;
  endfunction

  function bit is_still();
    return still_ui >= STILL_UI_MOST ||
           $realtime - next_start > WORDS_LATE * word_time;
  endfunction
endclass
