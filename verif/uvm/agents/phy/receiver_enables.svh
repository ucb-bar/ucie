// Records since when each Receiver of the die has been enabled, because a
// Receiver isn't usable directly after it was enabled
class receiver_enables extends uvm_object;
  virtual word_port_if word_port_vif;

  local lane_set_t data_on;
  local bit valid_on;
  local bit track_on;
  local bit clock_on;
  local realtime data_since[DATA_LANES];
  local realtime valid_since;
  local realtime track_since;
  local realtime clock_since;

  `uvm_object_utils(receiver_enables)

  function new(string name = "");
    super.new(name);
  endfunction

  task follow();
    forever begin
      note_changes();
      @(word_port_vif.receive_data_enable or word_port_vif.receive_valid_enable or
        word_port_vif.receive_track_enable or word_port_vif.receive_clock_enable);
    end
  endtask

  local function void note_changes();
    lane_set_t risen = word_port_vif.receive_data_enable & ~data_on;
    foreach (data_since[lane]) if (risen[lane]) data_since[lane] = $realtime;
    if (word_port_vif.receive_valid_enable && !valid_on) valid_since = $realtime;
    if (word_port_vif.receive_track_enable && !track_on) track_since = $realtime;
    if (word_port_vif.receive_clock_enable && !clock_on) clock_since = $realtime;
    clock_on = word_port_vif.receive_clock_enable;
    data_on = word_port_vif.receive_data_enable;
    valid_on = word_port_vif.receive_valid_enable;
    track_on = word_port_vif.receive_track_enable;
  endfunction

  function lane_set_t data_ready(realtime settling_time);
    lane_set_t ready = '0;
    foreach (data_since[lane])
      ready[lane] = data_on[lane] &&
                    $realtime - data_since[lane] >= settling_time;
    return ready;
  endfunction

  function bit valid_ready(realtime settling_time);
    return valid_on && $realtime - valid_since >= settling_time;
  endfunction

  function bit track_ready(realtime settling_time);
    return track_on && $realtime - track_since >= settling_time;
  endfunction

  // Enable of the clock Receiver applies to both phases
  function bit clock_ready(realtime settling_time);
    return clock_on && $realtime - clock_since >= settling_time;
  endfunction
endclass
