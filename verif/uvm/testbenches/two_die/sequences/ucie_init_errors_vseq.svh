// One wrong UI at regular intervals in a pattern of MBINIT. A Lane works there
// after 16 consecutive patterns without an error, whatever other errors it has.
class ucie_init_errors_vseq extends ucie_link_vseq;
  localparam int PATTERNS  = 128;
  localparam int RUN       = 16;
  localparam int NUMBER_UI = 16;
  localparam int FRAME_UI  = 8;

  // Clock runs for 16 cycles and is low for 8, with two UI each
  localparam int CLOCK_UI   = 48;
  localparam int CLOCK_RUNS = 16;

  // Wrong UI of the clock gives a level that lasts three UI, so two edges are
  // missing
  localparam int      SKIPPED_UI = 2;

  // Errors start shortly after the beginning of the pattern, and each of
  // them shortly after the beginning of a UI, away from the edges of data and
  // clock
  localparam int      FIRST_UI   = 64;
  localparam real     INTO_UI    = 0.1;
  localparam realtime UI         = 250ps;
  localparam realtime LOOK_TIME  = 10ns;
  localparam int      SOME_WORDS = 64;

  local ltsm_state_e state;
  local int          die;
  local lanes_t      lanes;
  local int          size;
  local int          lasting = 1;

  `uvm_object_utils(ucie_init_errors_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    string description;
    bit    enough;
    fork
      start_memories();
    join_none
    choose_target();
    judge_width_here();

    // With this distance between the errors there are enough whole patterns
    // between them
    enough = cfg.wrong_every >= (RUN + 1) * size;
    description = $sformatf("one wrong UI in %0d on %s out of %s in %s",
                       cfg.wrong_every, cfg.wrong_on,
                       ucie_env_cfg::die_name(die), state.name());
    if (cfg.good_run > 0) begin
      enough = cfg.good_run >= RUN;
      description = $sformatf("%0d good patterns in a row on %s out of %s in %s",
                         cfg.good_run, cfg.wrong_on,
                         ucie_env_cfg::die_name(die), state.name());
    end
    `uvm_info("init_errors", description, UVM_LOW)
    num_words = SOME_WORDS;
    fork
      if (enough || cfg.wrong_on == "lane") train_links(0);
      else train_in_vain(description, 0);
      if (cfg.good_run > 0) leave_a_run();
      else spoil_pattern();
    join
    if (!enough && cfg.wrong_on != "lane") check_ended_here(description);
    if (state == LtsmStateReversalMb && (enough || cfg.wrong_on != "valid"))
      check_result(description, enough);
    if (!enough && cfg.wrong_on != "lane") return;
    check_rate();
    if (check_link_up({"with ", description})) begin
      check_width(description, enough || state == LtsmStateReversalMb);
      send_traffic();
    end
  endtask

  local function void choose_target();
    die   = $urandom_range(NUM_DIES - 1);
    lanes = cfg.wrong_on == "lanes" ? '1 :
            cfg.wrong_on == "lane"  ? 1 << $urandom_range(UCIE_LANES - 1) : '0;
    case (cfg.wrong_in)
      "repairclk": begin
        state   = LtsmStateRepairClk;
        size    = CLOCK_UI;
        lasting = SKIPPED_UI;
      end
      "repairval": begin state = LtsmStateRepairVal;  size = FRAME_UI;  end
      "reversal":  begin state = LtsmStateReversalMb; size = NUMBER_UI; end
      "repairmb":  begin state = LtsmStateRepairMb;   size = NUMBER_UI; end
      default: `uvm_fatal("init_errors", {"no state for ", cfg.wrong_in})
    endcase
  endfunction

  // Training that fails before the step never reaches it
  local task wait_for_step();
    while (cfg.log[die].state() != state && !both_failed()) #(LOOK_TIME);
  endtask

  local task spoil_pattern();
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    int             next     = FIRST_UI;
    wait_for_step();
    if (both_failed()) return;
    if (state == LtsmStateRepairClk) @(posedge link_vif.tx_clk_p);
    else @(posedge link_vif.tx_valid);
    repeat ((PATTERNS * size - FIRST_UI - 1) / cfg.wrong_every + 1) begin
      wait_ui(link_vif, next);
      #((INTO_UI + 0.5) * UI);
      link_vif.noise       = lanes;
      link_vif.noise_valid = cfg.wrong_on == "valid";
      link_vif.skip_clk    = cfg.wrong_on == "clock";
      #(lasting * UI);
      link_vif.noise       = '0;
      link_vif.noise_valid = 0;
      link_vif.skip_clk    = 0;
      next                 = cfg.wrong_every - lasting;
    end
  endtask

  // Lane stays low except for a number of consecutive whole patterns, at
  // any position among the 128. It changes while the pattern itself is low, so
  // no pattern is cut.
  local task leave_a_run();
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    int             first    = $urandom_range(PATTERNS - cfg.good_run);
    wait_for_step();
    if (both_failed()) return;
    keep_low(link_vif, 1);
    skip_patterns(link_vif, first);
    keep_low(link_vif, 0);
    skip_patterns(link_vif, cfg.good_run);
    keep_low(link_vif, 1);
    skip_patterns(link_vif, PATTERNS - first - cfg.good_run);
    keep_low(link_vif, 0);
    `uvm_info("init_errors", $sformatf("the good ones began with number %0d",
                                       first), UVM_LOW)
  endtask

  local function void keep_low(virtual link_if link_vif, bit enable);
    if (cfg.wrong_on == "track") link_vif.skip_track = enable;
    else link_vif.skip_clk = enable;
  endfunction

  local task skip_patterns(virtual link_if link_vif, int count);
    repeat (count) begin
      repeat (CLOCK_RUNS) @(posedge link_vif.tx_clk_p);
      @(negedge link_vif.tx_clk_p);
      #(UI);
    end
  endtask

  // Clock of the die marks each UI, as its rate deviates slightly from the
  // nominal one. Its edges are in the middle of a UI. The pattern of the clock
  // has idle times without an edge, so there the position is computed from the
  // time.
  local task wait_ui(virtual link_if link_vif, int count);
    if (state == LtsmStateRepairClk) begin
      #((count - 1) * UI);
      @(posedge link_vif.tx_clk_p);
    end else repeat (count) @(link_vif.tx_clk_p);
  endtask

  // Step that finds the bad Lane is the last one of this training. A
  // failure in another step would leave the dies in TRAINERROR as well.
  local function void check_ended_here(string description);
    foreach (cfg.log[i])
      if (cfg.log[i].visits(state) == 0 || cfg.log[i].visits(state.next()) > 0)
        `uvm_error("init_errors_step", $sformatf(
          "expected %s to get to %s and no further with %s",
          ucie_env_cfg::die_name(i), state.name(), description))
  endfunction

  // Remote's report for each Lane after the first pattern
  local function void check_result(string description, bit enough);
    lanes_t expected     = enough ? '1 : ~lanes;
    lanes_t actual_lanes = cfg.log[NUM_DIES - 1 - die].first_reversal;
    if (actual_lanes != expected)
      `uvm_error("init_errors_lanes", $sformatf(
        "expected Lanes 0x%0h to pass with %s, actual 0x%0h", expected, description, actual_lanes))
  endfunction

  local function void check_width(string description, bit whole);
    lanes_t half  = lanes[UCIE_LANES/2-1:0] != 0 ? lanes_of(LaneMapLanes8To15) :
                                                   lanes_of(LaneMapLanes0To7);
    lanes_t used  = whole ? '1 : half;
    foreach (cfg.log[i])
      if (cfg.log[i].tx_lanes() != used)
        `uvm_error("init_errors_width", $sformatf(
          "expected Lanes 0x%0h on %s with %s, actual 0x%0h", used,
          ucie_env_cfg::die_name(i), description, cfg.log[i].tx_lanes()))
  endfunction
endclass
