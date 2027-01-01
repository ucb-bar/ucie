// Faults that the channel applies to the Lanes of one direction
class channel_faults extends uvm_object;
  // Lane reversal in the connection of the two packages
  bit             is_reversed;
  int unsigned    module_lanes = verif_cfg_pkg::N_LANES;

  // Lanes in the order of lane_levels_s that arrive as noise or at one level,
  // from this rate up
  lane_levels_s   broken;
  lane_levels_s   stuck_low;
  lane_levels_s   stuck_high;
  data_rate_e     fails_from = DataRate4Gt;

  // Single bit errors in the pattern of one test
  counted_errors  counted;

  `uvm_object_utils(channel_faults)

  function new(string name = "");
    super.new(name);
    counted = counted_errors::type_id::create("counted");
  endfunction

  function lane_levels_s spoiled_at(data_rate_e rate);
    if (rate < fails_from) return '0;
    return broken | stuck_low | stuck_high;
  endfunction
endclass
