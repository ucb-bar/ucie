// Phase writes of software to one die. The clock block stops the clock once
// for each of them, which the spec doesn't allow, so the checker of a running
// clock counts these stops. Any other stop is an error. This class determines
// which stops are explained by a write.
class phase_write_log extends uvm_subscriber #(tl_seq_item);
  // Delay from the write to the stop, from the structure of the clock block and
  // its gate. This part is in chip clocks. It consists of the buffer behind the
  // register port, the comparison with the old phase, and the flop of the
  // enable.
  localparam int PORT_BUFFER = 1;
  localparam int FINDS_NEW   = 1;
  localparam int ENABLE_FLOP = 1;

  // This part is in transmitter clocks. It consists of the synchronizer of the
  // gate, one clock for a late one, and one more as the gate of the forwarded
  // clock runs on the shifted clock
  localparam int GATE_FLOPS = 6;
  localparam int LATE_FLOP  = 1;
  localparam int SHIFTED    = 1;

  // Length of the stop itself, in chip clocks after the dwell time of the
  // register. The new phase is applied, and the dividers settle before the gate
  // opens. The gate opens with the same delay as it closed, except for a late
  // synchronizer and an edge that it just missed.
  localparam int PHASE_GOES_IN = 1;
  localparam int DIVIDER_TIME  = 4;
  localparam int MISSED_EDGE   = 1;

  // Ideal PHY of this testbench sends up to four words late, less one UI,
  // and then the word that it accepted last. After a stop it skips the first
  // one, as it measures the UI again.
  localparam int SENDER_UI = 5 * UI_PER_WORD - 1;
  localparam int UNSENT_UI = UI_PER_WORD;

  // Both times are measured from one clock edge to another. The delay line is
  // the complete one of the forwarded clock.
  localparam int  EDGE_UI = 1;
  localparam int  TAPS    = 64;
  localparam real TAP_PS  = 1.6;

  localparam string PHASES [] = '{"clkPhaseSel", "txClkPhase"};

  ucie_env_cfg   cfg;
  ucie_reg_block regs;
  int            die;

  // Longest time from a write to the last edge before its stop
  realtime       slowest;

  local realtime last_write_at;
  local int unsigned writes;

  // Writes that no stop has followed yet
  local realtime waiting [$];

  `uvm_component_utils(phase_write_log)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void write(tl_seq_item t);
    if (!t.is_write()) return;

    // Without this bit a write doesn't close the gate
    if (regs.word("clkPhaseAutoApply").get_mirrored_value() == 0) return;
    foreach (PHASES[i])
      if (t.address == regs.word(PHASES[i]).get_address())
      begin
        waiting.push_back(t.start_time);
        last_write_at = t.start_time;
        writes++;
      end
  endfunction

  function string last_write(realtime stop);
    if (writes == 0) return "without any phase write";
    return $sformatf("%0.1f ns after phase write %0d", (stop - last_write_at) / 1ns,
                     writes);
  endfunction

  // One write explains one stop, and only one that begins shortly after it
  function bit explains(realtime stop);
    while (waiting.size() > 0 && waiting[0] + latest_stop() < stop)
      void'(waiting.pop_front());
    if (waiting.size() == 0 || waiting[0] > stop) return 0;
    if (stop - waiting[0] > slowest) slowest = stop - waiting[0];
    void'(waiting.pop_front());
    return 1;
  endfunction

  function realtime latest_stop();
    return (PORT_BUFFER + FINDS_NEW + ENABLE_FLOP) * chip_clock() +
           (GATE_FLOPS + LATE_FLOP + SHIFTED) * tx_clock() + delay_line() +
           (EDGE_UI + (cfg.phy == "none" ? SENDER_UI : 0)) * ui();
  endfunction

  // New phase can be later than the old one by the whole delay line
  function realtime longest_stop();
    int dwell = int'(regs.word("clkCfgGateDwell").get_mirrored_value());
    return (dwell + PHASE_GOES_IN + DIVIDER_TIME) * chip_clock() +
           (LATE_FLOP + MISSED_EDGE) * tx_clock() + delay_line() +
           (EDGE_UI + (cfg.phy == "none" ? UNSENT_UI : 0)) * ui();
  endfunction

  function realtime chip_clock();
    return 2 * cfg.clock_vif[die].chip_half_ps * 1ps;
  endfunction

  local function realtime ui();
    return 1000.0 / rate_gts(rate_e'(cfg.phy_port[die].phy_port_vif.rate)) * 1ps;
  endfunction

  // One clock period has two edges, or four with two clocks a quarter apart
  local function realtime tx_clock();
    return (cfg.link_cfg[die].link_vif.quarter ? 4 : 2) * ui();
  endfunction

  local static function realtime delay_line();
    return TAPS * TAP_PS * 1ps;
  endfunction
endclass
