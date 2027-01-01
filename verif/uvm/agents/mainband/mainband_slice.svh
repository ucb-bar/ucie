// Consecutive UI on all Lanes, with the set of Lanes that are driven
typedef struct packed {
  lane_set_t data;
  bit        valid;
  bit        clock;
  bit        track;
} lane_drives_s;

class mainband_slice extends uvm_object;
  lane_levels_s levels[];
  lane_drives_s drives;
  data_rate_e   rate;

  // Valid as the Transmitter sent it, before errors of the channel
  bit           sent_valid[];

  // Idle UI with a clock directly before a pattern
  bit           is_before_start;

  // Start time of the first UI at the pins where the slice was sampled
  realtime      start;

  `uvm_object_utils(mainband_slice)

  function new(string name = "");
    super.new(name);
  endfunction

  function realtime unit_interval();
    return unit_interval_of(rate);
  endfunction

  function realtime end_time();
    return start + levels.size() * unit_interval();
  endfunction

  function mainband_slice copy_shape();
    mainband_slice slice = mainband_slice::type_id::create("slice");
    slice.levels = new[levels.size()](levels);
    slice.sent_valid = new[sent_valid.size()](sent_valid);
    slice.drives = drives;
    slice.rate = rate;
    slice.is_before_start = is_before_start;
    slice.start = start;
    return slice;
  endfunction

  // Lane that isn't driven may read as any level
  function lane_levels_s read_levels(int unsigned ui);
    lane_levels_s seen = levels[ui];
    if (drives != '1) begin
      lane_set_t noise = lane_set_t'($urandom());
      bit [2:0] side_noise = 3'($urandom());
      seen.data = seen.data & drives.data | noise & ~drives.data;
      if (!drives.valid) seen.valid = side_noise[0];
      if (!drives.track) seen.track = side_noise[1];
      if (!drives.clock) {seen.clock_p, seen.clock_n} = {2{side_noise[2]}};
    end
    return seen;
  endfunction
endclass
