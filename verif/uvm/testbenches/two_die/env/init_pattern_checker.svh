// Counts the patterns that a die sends in the first three mainband steps, where
// no request describes the pattern. Its receiver accepts 16 good iterations in
// a row, so a link would come up even if the sender stopped far too early.
class init_pattern_checker extends uvm_component;
  typedef enum int {InitPatternNothing, InitPatternClock, InitPatternValid,
      InitPatternLaneId} init_pattern_e;

  localparam string CLOCK_START = "MBINIT.REPAIRCLK init resp";
  localparam string CLOCK_END   = "MBINIT.REPAIRCLK result req";
  localparam string VALID_START = "MBINIT.REPAIRVAL init resp";
  localparam string VALID_END   = "MBINIT.REPAIRVAL result req";
  localparam string LANE_START  = "MBINIT.REVERSALMB clear error resp";
  localparam string LANE_END    = "MBINIT.REVERSALMB result req";
  localparam string LANE_STEP   = "MBINIT.REVERSALMB init req";

  localparam int ITERATIONS = 128;

  // One iteration of the clock pattern has 16 cycles and is then low for 8
  localparam int      CLOCK_RUNS  = 16;
  localparam int      CLOCK_RESTS = 8;
  localparam int      LANE_ID_UI  = 16;
  localparam int      HIGH_UI     = 4;
  localparam realtime UI          = 250ps;

  // Tolerance for jitter and for a slightly inaccurate reference
  localparam realtime CLOSE  = UI / 4;

  ucie_env_cfg    cfg;
  train_log       log;
  virtual link_if link_vif;

  uvm_analysis_imp_packet_out #(sb_packet, init_pattern_checker)
    packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, init_pattern_checker)
    packet_in_export;

  local init_pattern_e    running = InitPatternNothing;

  // Die repeats its Lane numbers after it has reversed its Lanes
  local bit          crosses;
  local lanes_t      bits     [$];
  local int unsigned measured [init_pattern_e];

  `uvm_component_utils(init_pattern_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  // Each frame of Valid restarts the time reference, as an offset of the clock
  // adds up over the whole pattern. The edges of an analog PHY are too far from
  // these times.
  task run_phase(uvm_phase phase);
    if (!cfg.shows_released_lanes()) return;
    forever begin
      @(posedge link_vif.tx_valid iff running == InitPatternLaneId &&
        link_vif.tx_valid === 1'b1);
      #(UI / 2);
      for (int i = 0; i < GROUP_UI; i++) begin
        if (i > 0) #(UI);
        bits.push_back(link_vif.tx_data);
      end
    end
  endtask

  function void write_packet_in(sb_packet packet);
    if (!packet.is_message()) return;
    case (packet.msg_name())
      CLOCK_START: start(InitPatternClock);
      VALID_START: start(InitPatternValid);
      LANE_START:  start(InitPatternLaneId);
      default: ;
    endcase
  endfunction

  local function void start(init_pattern_e pattern);
    running = pattern;
    bits.delete();
    link_vif.clear_init_patterns();
  endfunction

  function void write_packet_out(sb_packet packet);
    init_pattern_e ended = InitPatternNothing;
    if (!packet.is_message()) return;
    case (packet.msg_name())
      LANE_STEP: crosses = 0;
      CLOCK_END: ended   = InitPatternClock;
      VALID_END: ended   = InitPatternValid;
      LANE_END:  ended   = InitPatternLaneId;
      default: ;
    endcase
    if (ended == InitPatternNothing || ended != running) return;
    running = InitPatternNothing;
    if (!measured.exists(ended)) measured[ended] = 0;
    measured[ended]++;
    case (ended)
      InitPatternClock: begin
        check_clock(0, "clock P");
        check_clock(1, "clock N");
        check_clock(2, "Track");
      end
      InitPatternValid:   check_frames(ITERATIONS);
      InitPatternLaneId: begin
        check_frames(ITERATIONS * LANE_ID_UI / GROUP_UI);
        if (cfg.shows_released_lanes()) check_numbers();
        crosses = 1;
      end
      default: ;
    endcase
  endfunction

  local static function bit is_near(realtime measured_time, realtime wanted);
    return measured_time > wanted - CLOSE && measured_time < wanted + CLOSE;
  endfunction

  // Last burst isn't followed by an idle time yet
  local function void check_clock(int index, string description);
    clk_pattern_t clock_pattern    = link_vif.clk_pattern[index];

    // Time from the last falling edge of a burst to the first one of the next
    // burst
    realtime      rest = (CLOCK_RESTS + 1) * 2 * UI;
    link_vif.end_burst(clock_pattern);
    if (clock_pattern.bursts != ITERATIONS)
      `uvm_error("init_clock_count", $sformatf(
        {"expected %0d iterations of the clock pattern on %s, actual %0d, of %0d ",
         "to %0d cycles, %0.2f to %0.2f ns from the last to the next edge"},
        ITERATIONS, description, clock_pattern.bursts, clock_pattern.fewest, clock_pattern.most,
            clock_pattern.shortest_rest / 1ns,
        clock_pattern.longest_rest / 1ns))
    else if (clock_pattern.fewest != CLOCK_RUNS || clock_pattern.most != CLOCK_RUNS ||
             !is_near(clock_pattern.shortest_rest, rest) || !is_near(clock_pattern.longest_rest,
                 rest))
      `uvm_error("init_clock_shape", $sformatf(
        {"expected %0d cycles and %0d low each time on %s, actual %0d to %0d ",
         "cycles with %0.2f to %0.2f ns from the last to the next edge"},
        CLOCK_RUNS, CLOCK_RESTS, description, clock_pattern.fewest, clock_pattern.most,
            clock_pattern.shortest_rest / 1ns,
        clock_pattern.longest_rest / 1ns))
    if (clock_pattern.longest_high > UI + CLOSE)
      `uvm_error("init_clock_low", $sformatf(
        "expected %s low between the iterations, it was high for %0.2f ns",
        description, clock_pattern.longest_high / 1ns))
  endfunction

  // Four UI high and four low, back to back, with the clock running throughout
  local function void check_frames(int frames);
    valid_pattern_t clock_pattern = link_vif.valid_pattern;
    if (clock_pattern.frames != frames)
      `uvm_error("init_valid_count", $sformatf(
        "expected %0d frames of Valid, actual %0d", frames, clock_pattern.frames))
    else if (!is_near(clock_pattern.shortest_high, HIGH_UI * UI) ||
             !is_near(clock_pattern.longest_high, HIGH_UI * UI) ||
             !is_near(clock_pattern.shortest_period, GROUP_UI * UI) ||
             !is_near(clock_pattern.longest_period, GROUP_UI * UI))
      `uvm_error("init_valid_shape", $sformatf(
        {"expected Valid high for 1 ns every 2 ns, actual %0.2f to %0.2f ns ",
         "every %0.2f to %0.2f ns"}, clock_pattern.shortest_high / 1ns,
        clock_pattern.longest_high / 1ns, clock_pattern.shortest_period / 1ns,
            clock_pattern.longest_period / 1ns))
    if (clock_pattern.clk_edges < frames * GROUP_UI)
      `uvm_error("init_valid_clock", $sformatf(
        "expected a clock edge for each of %0d UI, actual %0d edges",
        frames * GROUP_UI, clock_pattern.clk_edges))
  endfunction

  local function void check_numbers();
    training_pattern spec  = new(PATTERN_LANE_ID);
    int              lanes = log.narrow ? UCIE_LANES / 2 : UCIE_LANES;
    lanes_t          wrong = '0;
    foreach (bits[i]) begin
      lanes_t numbers = spec.next();
      for (int lane = 0; lane < lanes; lane++) begin
        int pin = crosses ? lanes - 1 - lane : lane;
        if (bits[i][pin] !== numbers[lane]) wrong[pin] = 1;
      end
    end
    if (wrong != 0 || bits.size() == 0)
      `uvm_error("init_lane_numbers", $sformatf(
        "expected the number of its Lane on each pin%s, pins 0x%0h differ",
        crosses ? ", crossed" : "", wrong))
  endfunction

  function void report_phase(uvm_phase phase);
    string text = "";
    foreach (measured[pattern])
      text = {text, $sformatf(" %s %0d", pattern.name(), measured[pattern])};
    `uvm_info("init_patterns", {"patterns of MBINIT counted,", text}, UVM_LOW)
  endfunction
endclass
