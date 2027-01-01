typedef enum int {
  TrainingClockRunsUntilLinkUp,
  TrainingClockEdgesBeforePresence
} training_clock_rule_e;

// Checks the edges of the transmit clock that the design requires from the PHY
// model. The clock runs during the whole training, so no link comes up without
// these edges.
class training_clock_checker extends
    protocol_checker #(training_clock_rule_e);
  virtual clock_start_if clock_start_vif;

  // Word of 32 UI at the lowest rate, in clocks of 800 MHz
  localparam int unsigned CONTROL_CLOCKS_MOST = 7;

  // Number of edges that a reset of the design needs on that clock
  localparam int unsigned EDGES_LEAST = 4;

  local int unsigned clocks_without_edge;
  local int unsigned training_edges;

  `uvm_component_utils(training_clock_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual clock_start_if)::get(
            this, "", "transmit_start_vif", clock_start_vif))
      `uvm_fatal("no_interface", "no interface named transmit_start_vif")
  endfunction

  virtual function string rule_name(training_clock_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    super.restart();
    clocks_without_edge = 0;
  endfunction

  // Counted on the clock itself, which may have its first edge after a reset
  // before the control clock detects the end of that reset. A reset that begins
  // with pl_inband_pres asserted keeps the count, so the counter restarts at
  // the end of the reset.
  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(negedge clock_start_vif.reset);
        training_edges = 0;
      end
      forever begin
        @(clock_start_vif.monitor_cb);
        if (clock_start_vif.monitor_cb.reset === 0 && clock_start_vif.monitor_cb.is_training)
          training_edges++;
      end
    join
  endtask

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    if (now.fdi.pl_inband_pres && !past.fdi.pl_inband_pres)
      `AGENT_CHECK_RULE(TrainingClockEdgesBeforePresence, training_edges >= EDGES_LEAST,
                  ("expected %0d edges in the training, actual %0d",
                   EDGES_LEAST, training_edges))
    if (!clock_start_vif.is_training) clocks_without_edge = 0;
    else begin
      clocks_without_edge++;
      `AGENT_CHECK_RULE(TrainingClockRunsUntilLinkUp,
                  clocks_without_edge <= CONTROL_CLOCKS_MOST,
                  ("expected an edge in %0d control clocks, actual none in %0d",
                   CONTROL_CLOCKS_MOST, clocks_without_edge))
    end
  endfunction

  virtual function void check_transmit_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s past_words,
      protocol_words_s words);
    clocks_without_edge = 0;
  endfunction
endclass
