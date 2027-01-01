// Front end of a Receiver. It has a sampler for each clock edge of a
// period, so it takes one sample for each edge and none while the clock is
// parked
class clocked_sampler extends uvm_object;
  bit is_quarter_rate;

  local bit last_p;
  local bit last_n;

  `uvm_object_utils(clocked_sampler)

  function new(string name = "");
    super.new(name);
  endfunction

  // After a high park the two phases of a quarter-rate clock fall together, and
  // two samplers then capture the same UI
  function int unsigned count_samples(lane_levels_s levels,
                                      bit is_clock_driven);
    int unsigned samples;
    if (is_clock_driven) begin
      if (levels.clock_p != last_p) samples++;
      if (is_quarter_rate && levels.clock_n != last_n) samples++;
    end else levels = '0;
    last_p = levels.clock_p;
    last_n = levels.clock_n;
    return samples;
  endfunction
endclass
