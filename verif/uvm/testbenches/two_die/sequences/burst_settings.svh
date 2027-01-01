// Settings of one test of the clock against the data, as a remote or software
// may choose them. They are randomized over the whole range of the spec, and
// most of them can pass.
class burst_settings extends uvm_object;
  typedef enum int {BurstKindWhole, BurstKindUneven, BurstKindShortIdle, BurstKindEmpty,
      BurstKindSteady, BurstKindTight} burst_kind_e;

  // Limit for a testbench pattern. The die's own pattern has 4096 UI, and the
  // one of the testbench has to end first
  localparam int MOST_UI    = 3800;
  localparam int LANE_ID_UI = 16;

  // Extra UI of a burst that ends inside a group, which is only allowed for
  // tests without Valid
  localparam int CUT_GROUP_IDLE = 4;
  localparam int SHORT_IDLE_UI  = 4;

  // Lane works after this many consecutive correct iterations
  localparam int LANE_ID_RUN    = 16;
  localparam int GROUP_UI       = 8;
  localparam int POSTAMBLE_UI   = 16;
  localparam int MOST_POSTAMBLE = 96;

  rand burst_kind_e kind;
  rand int unsigned burst;
  rand int unsigned idle;
  rand int unsigned iterations;
  rand bit          numbered;
  rand bit          stops;
  rand int unsigned postamble;
  rand int unsigned lead_in;

  // Only Valid is tested, so the bursts need whole groups
  bit               valid_only;

  // Die itself sends the pattern. It never starts a test with settings that
  // it can't send.
  bit               own;

  // Clock has to stop between bursts, more than once
  bit               has_to_stop;

  // Link depends on the result of this test
  bit               has_to_pass;

  // If set, the only kind of burst to draw, or the only idle time between
  // bursts
  string only_kind;
  int    only_idle = -1;

  // Several bursts with an idle time in this range, if there is one
  bit          in_range;
  int unsigned least_idle;
  int unsigned most_idle;

  // Each burst is a single group, or leaves a single group in its last 32 UI,
  // or neither
  bit lone_group;
  bit leaves_group;
  bit fills_more;

  // Size of every burst in UI, the idle time, the clock after the bursts
  // and their number. Each is used only if the run fixes it
  int fixed_ui;
  int fixed_idle = -1;
  int fixed_postamble;
  int fixed_times;

  // Longest pattern of all bursts together
  int unsigned      most_ui = MOST_UI;

  constraint kind_c {
    kind dist {BurstKindWhole := 50, BurstKindUneven := 15, BurstKindShortIdle := 10,
        BurstKindEmpty := 5,
               BurstKindSteady := 10, BurstKindTight := 10};
    numbered dist {0 := 1, 1 := 1};
    solve kind, numbered before burst, idle, iterations;
  }
  constraint only_c {
    only_kind == "steady"     -> kind == BurstKindSteady;
    only_kind == "whole"      -> kind == BurstKindWhole;
    only_kind == "short_idle" -> kind == BurstKindShortIdle;
    only_kind == "refused"    -> kind inside {BurstKindUneven, BurstKindEmpty};
    only_kind == "lane_id"    -> numbered && kind inside {BurstKindWhole, BurstKindSteady};
    only_kind == "lfsr"       -> !numbered && kind == BurstKindWhole;
    only_kind == "tight"      -> kind == BurstKindTight;
    only_kind == "part_word"  -> kind == BurstKindSteady && burst % WORD_UI != 0;
    only_kind == "part_ids"   -> numbered && kind == BurstKindSteady &&
                                 burst % WORD_UI != 0;
    only_kind == "part_run"   -> numbered && kind == BurstKindWhole &&
                                 burst % WORD_UI != 0;
    only_kind == "part_lfsr"  -> !numbered && kind == BurstKindSteady &&
                                 burst % WORD_UI != 0;
    only_kind == "cut"        -> !numbered && kind == BurstKindSteady &&
                                 burst % GROUP_UI != 0;

    // Spec allows less idle time than is needed to fill the last 32 UI of a
    // burst, which the die of the design can't send or receive. Only the list
    // entries that show this limit use it.
    only_kind != "tight"      -> kind != BurstKindTight;
    own && !(only_kind inside {"refused", "tight"}) ->
      kind inside {BurstKindWhole, BurstKindShortIdle, BurstKindSteady};

    // Lane numbers continue over the gaps, so all bursts together need
    // enough of them. The design's receiver needs whole words to detect a run.
    only_kind == "too_short"  -> numbered && kind == BurstKindWhole &&
                                 burst % WORD_UI == 0 &&
                                 burst * iterations < LANE_ID_RUN * LANE_ID_UI;
    has_to_pass    -> kind inside {BurstKindWhole, BurstKindShortIdle, BurstKindSteady} &&
                      burst * iterations >= LANE_ID_RUN * LANE_ID_UI;
    has_to_pass && numbered && kind == BurstKindWhole && only_kind != "part_run" ->
      burst % WORD_UI == 0;
    fixed_ui > 0   -> burst == fixed_ui;
    fixed_ui > 0 && only_kind == "" -> kind == BurstKindWhole;
    fixed_ui > 0 && has_to_pass && only_kind != "lfsr" -> numbered;
    fixed_ui > 0 && fixed_idle >= 0 -> idle == fixed_idle;
    fixed_ui > 0 && fixed_postamble > 0 -> postamble == fixed_postamble;
    fixed_ui > 0 && fixed_times > 0 -> iterations == fixed_times;
    lone_group     -> burst == GROUP_UI;
    leaves_group   -> burst % WORD_UI == GROUP_UI && burst > GROUP_UI;
    fills_more     -> burst % WORD_UI != GROUP_UI;
    only_idle >= 0 -> kind == BurstKindWhole && idle == only_idle && iterations > 1;
    in_range       -> kind == BurstKindWhole && idle inside {[least_idle:most_idle]} &&
                      iterations > 1;
  }
  constraint size_c {
    burst      <= most_ui;
    idle       <= most_ui;
    iterations <= most_ui;
    (burst + idle) * iterations <= most_ui;
    kind == BurstKindWhole      -> burst > 0 && burst % WHOLE_BURST_UI == 0 &&
                          idle >= (WORD_UI - burst % WORD_UI) % WORD_UI &&
                          iterations > 0;

    // Next burst begins in the 32 UI that contain the end of this one
    kind == BurstKindTight      -> burst > 0 && burst % WHOLE_BURST_UI == 0 &&
                          burst % WORD_UI != 0 && iterations > 1 &&
                          idle < WORD_UI - burst % WORD_UI;
    kind == BurstKindUneven     -> burst % WHOLE_BURST_UI != 0 && iterations > 0 &&
                          idle >= CUT_GROUP_IDLE;
    kind == BurstKindShortIdle -> burst > 0 && burst % WORD_UI == 0 &&
                          idle < SHORT_IDLE_UI && iterations > 0;
    kind == BurstKindEmpty      -> burst == 0 || iterations == 0;
    kind == BurstKindSteady     -> burst > 0 && idle == 0 && iterations == 1;
    kind == BurstKindSteady && only_kind != "cut" -> burst % WHOLE_BURST_UI == 0;

    // Spec requires whole iterations of these patterns
    numbered   -> burst % LANE_ID_UI == 0;
    valid_only -> burst % GROUP_UI == 0 && !numbered;
  }
  constraint spread_c {
    kind != BurstKindSteady -> burst dist {[0:64] :/ 40, [65:512] :/ 40,
                                  [513:MOST_UI] :/ 20};
    idle dist {[0:3] :/ 20, 4 := 15, [5:24] :/ 25, [25:128] :/ 30,
               [129:MOST_UI] :/ 10};
  }

  // Minimum postamble of the spec is the most frequent one. The clock can
  // only stop in a gap that leaves whole groups for it.
  constraint clock_c {
    postamble inside {[POSTAMBLE_UI:MOST_POSTAMBLE]};
    postamble dist {POSTAMBLE_UI := 50, [POSTAMBLE_UI+1:24] :/ 30,
                    [25:MOST_POSTAMBLE] :/ 20};
    (burst + postamble) % 2 == 0;
    stops -> burst % 2 == 0 && idle >= postamble + GROUP_UI &&
             (idle - postamble) % GROUP_UI == 0;
    has_to_stop -> kind == BurstKindWhole && stops && iterations > 2;

    // High park ends before the clock goes low for the next burst
    lead_in inside {[1:GROUP_UI]};
    idle >= postamble + GROUP_UI -> lead_in < idle - postamble;
  }

  `uvm_object_utils(burst_settings)

  function new(string name = "");
    super.new(name);
  endfunction

  function test_request_t request();
    request              = '0;
    request.burst_mode   = kind != BurstKindSteady;
    request.burst        = burst;
    request.idle         = idle;
    request.iterations   = iterations;
    request.data_pattern = numbered ? PATTERN_LANE_ID : PATTERN_LFSR;
  endfunction

  virtual function string convert2string();
    string pattern = "the LFSR";
    string clock   = "";
    if (numbered) pattern = "Lane numbers";
    if (valid_only) pattern = "Valid only";
    if (stops) clock = ", clock may stop in the gaps";
    return $sformatf(
      "%s, %0d times %0d UI of %s with %0d idle, postamble %0d%s",
      kind.name(), iterations, burst, pattern, idle, postamble, clock);
  endfunction
endclass
