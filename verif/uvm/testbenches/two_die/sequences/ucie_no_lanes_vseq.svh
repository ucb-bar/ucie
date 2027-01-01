// Test of the Lanes that no Lane can pass, so no link may come up. The first
// die that detects this ends the training, possibly before the other one does.
class ucie_no_lanes_vseq extends ucie_link_vseq;
  `uvm_object_utils(ucie_no_lanes_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int unsigned knew;
    judge_width_here();
    train_in_vain("bursts too short for any Lane to pass", 0);
    foreach (cfg.log[i]) begin
      if (cfg.log[i].no_lane_works()) knew++;
      else if (cfg.log[i].maps_sent.size() > 0)
        `uvm_error("no_lane_passes", {"expected no working Lane on ",
                                ucie_env_cfg::die_name(i)})
    end
    if (knew == 0)
      `uvm_error("no_lanes_nobody", "expected a die that found no working Lane")

    // Bursts of any length for the training at the end of every run. The failed
    // training ended before it could restore the test's settings.
    cfg.burst_kind  = "";
    cfg.burst_ui    = 0;
    cfg.burst_idle  = -1;
    cfg.burst_times = 0;
    foreach (cfg.debug_test[i]) cfg.debug_test[i].runs = 0;
  endtask
endclass
