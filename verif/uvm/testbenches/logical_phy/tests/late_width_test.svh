// Remote responds to {MBTRAIN.REPAIR apply degrade req} immediately and
// delays its own. Until that arrives the width of the remote is unknown to the
// design, so the design must not request the end. In each episode the first
// late code contains a width and the second one reports that none is left
class late_width_test extends lost_repair_test;
  localparam int unsigned DELAY_NS_LEAST = 1_000;
  localparam int unsigned DELAY_NS_MOST = 20_000;

  `uvm_component_utils(late_width_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.width_code_delay =
        $urandom_range(DELAY_NS_MOST, DELAY_NS_LEAST) * 1ns;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    foreach (env.lane_codes.late_codes[has_width])
      if (env.lane_codes.late_codes[has_width] < EPISODES)
        `uvm_error("late_width_given", $sformatf(
            "expected %0d late codes %s a width, actual %0d", EPISODES,
            has_width ? "with" : "without",
            env.lane_codes.late_codes[has_width]))
  endfunction
endclass
