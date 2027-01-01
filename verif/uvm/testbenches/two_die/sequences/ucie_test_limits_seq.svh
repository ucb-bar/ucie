// Sets the error threshold of a die's tests for each Lane, and the Lanes that
// its receiver excludes from the comparison
class ucie_test_limits_seq extends ucie_sw_seq;
  int unsigned lane_errors;
  lanes_t      masked;

  `uvm_object_utils(ucie_test_limits_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    write_field("ts4_repair_lane_mask_m0", "ts4_max_err_per_lane_m0",
                lane_errors);
    write_field("ts3_lane_mask_lo_m0", "ts3_lane_mask_lo_m0", masked);
    cfg.lane_errors[log.die_index] = lane_errors;
  endtask
endclass
