// Software of either die requests a pattern without bursts with a count that
// cuts a frame. A sender may complete that frame, and the remote may also stop
// at the count. The local Receiver compares the whole frames. That a count
// below one frame selects the usual length is an interpretation, because the
// spec doesn't define this case. Otherwise nothing could be compared
class cut_count_test extends every_rate_test;
  localparam int unsigned CUTS = 4;
  localparam int unsigned KINDS = 2;
  localparam int unsigned ONLY_WE = 0;
  localparam int unsigned ONLY_THE_REMOTE = 1;
  localparam int unsigned SIDES = 3;
  localparam int unsigned TESTS = 4;
  localparam logic [3:0] MBTRAIN_CODE = 3;

  // Largest threshold for which one more error still fits into a single
  // frame
  localparam int unsigned THRESHOLD_MOST = 3;
  localparam int unsigned SEEDS_WITH_A_CLEAN_ONE = 8;

  local start_request_watch requests;
  local pattern_kind_e kind;
  protected pattern_settings::partial_frame_length_e cut;
  local bit fills_frames;
  local bit stays_clean;

  // Applied after MBINIT
  local bit overrides_local_settings;
  local pattern_settings of_the_remote;
  local bit [15:0] valid_ui;

  `uvm_component_utils(cut_count_test)

  covergroup cuts with function sample(pattern_kind_e kind,
                                       pattern_settings::partial_frame_length_e cut,
                                       bit is_from_remote, bit fills_frames);
    option.per_instance = 1;
    option.comment = "D2C continuous patterns whose count cuts a frame";
    pattern: coverpoint kind {
      bins kinds[] = {PatternKindLfsr, PatternKindLaneId, PatternKindValid};
    }
    count: coverpoint cut;
    sender: coverpoint {is_from_remote, fills_frames} {
      bins ours = {2'b01};
      bins remote_stops = {2'b10};
      bins remote_continues = {2'b11};
    }
    all: cross pattern, count, sender;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cuts = new();
  endfunction

  // Seed selects the count, the pattern and the side whose software
  // requests it, and 24 consecutive seeds cover all combinations. One seed in
  // eight has no errors
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    int unsigned requester_side = side_in_use(seed);
    cut = pattern_settings::partial_frame_length_e'(seed % CUTS);
    kind = seed / CUTS % KINDS ? PatternKindLaneId : PatternKindLfsr;
    fills_frames = seed / (CUTS * KINDS * SIDES) % 2;
    stays_clean = $urandom_range(SEEDS_WITH_A_CLEAN_ONE - 1) == 0;
    super.adjust_config();
    cfg.remote.fills_frames = fills_frames;

    // Longest patterns take 16 us each at 4 GT/s, and the time limit of a
    // state is 60 us here
    cfg.remote.fewest_tests = cut == pattern_settings::PartialFrameLengthAllBitsSet ? 1 : TESTS;
    cfg.remote.most_tests = cfg.remote.fewest_tests;
    cfg.spoiled_tests_percent = stays_clean ? 0 : PERCENT;
    if (requester_side != ONLY_THE_REMOTE) begin
      overrides_local_settings = 1;
      cfg.test_setup.draw_cut(kind, cut);
      draw_threshold();
      cfg.test_setup.clock_phase = 0;
    end
    if (cut == pattern_settings::PartialFrameLengthFewFrames) begin
      cfg.remote.error_threshold = 16'($urandom_range(THRESHOLD_MOST));
      cfg.lane_error_threshold = 16'($urandom_range(THRESHOLD_MOST));
      cfg.test_setup.error_threshold = cfg.lane_error_threshold;
    end
    cfg.post_randomize();
    if (requester_side == ONLY_WE) return;
    of_the_remote = pattern_settings::type_id::create("of_the_remote");
    of_the_remote.draw_cut(kind, cut);
    valid_ui = pattern_settings::draw_cut_ui(GROUP_UI, cut);
    `uvm_info("reduced_iteration_counts", $sformatf("remote %s, Valid %0d UI",
        of_the_remote.convert2string(), valid_ui), UVM_LOW)
  endfunction

  protected virtual function int unsigned side_in_use(int unsigned seed);
    return seed / (CUTS * KINDS) % SIDES;
  endfunction

  // Design tests Valid without the other Lanes only if software requests it
  protected virtual function bit tests_local_valid();
    return 0;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    requests = start_request_watch::type_id::create("requests", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    requests.status = env.remote.status;
    env.sideband.packet_port.connect(requests.analysis_export);
  endfunction

  // MBINIT requires 16 consecutive good Lane IDs, which a few frames don't
  // contain
  virtual task run_stimulus();
    env.tuner.runs_tests = overrides_local_settings;
    fork
      begin
        // State may have any value before the first reset
        wait (env.remote.status.state == StateMbInitParam);
        wait (control_vif.link_state === MBTRAIN_CODE);
        cfg.overrides_tests = overrides_local_settings;
        control_vif.overrides_tests = overrides_local_settings;
        cfg.remote.debug_settings = of_the_remote;
        cfg.remote.debug_valid_ui = valid_ui;
      end
    join_none
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    bit [1:0] failed_at_local, of_the_remotes;
    super.check_phase(phase);
    foreach (requests.starts[i]) begin
      bit is_valid = requests.starts[i].trains_valid;
      bit [15:0] ui = requests.starts[i].burst_ui;
      if (requests.starts[i].is_ours) begin
        if (!overrides_local_settings || ui != cfg.test_setup.burst_ui) continue;
        failed_at_local[is_valid] = 1;

        // Count also applies to Valid, whose frames are shorter
        if (!is_valid || is_cut_for_valid(ui))
          cuts.sample(is_valid ? PatternKindValid : kind, cut, 0, 1);
      end else if (of_the_remote != null &&
                   ui == (is_valid ? valid_ui : of_the_remote.burst_ui)) begin
        of_the_remotes[is_valid] = 1;
        cuts.sample(is_valid ? PatternKindValid : kind, cut, 1, fills_frames);
      end
    end
    if (overrides_local_settings &&
            (!failed_at_local[0] || tests_local_valid() && !failed_at_local[1]) ||
        of_the_remote != null && of_the_remotes != '1)
      `uvm_error("iteration_count_reduced", $sformatf(
          {"expected tests of data, and of Valid where that side does it, ",
           "actual 0b%02b of the design and 0b%02b of the remote"},
          failed_at_local, of_the_remotes))
    if (!stays_clean &&
        (overrides_local_settings && env.test_errors.irregular_patterns_changed[1] == 0 ||
         of_the_remote != null && env.test_errors.irregular_patterns_changed[0] == 0))
      `uvm_error("data_errors_injected", $sformatf(
          {"expected such a pattern with wrong UI on data for the tests of ",
           "each side in use, actual %0d for the design's and %0d for the remote's"},
          env.test_errors.irregular_patterns_changed[1],
          env.test_errors.irregular_patterns_changed[0]))
  endfunction

  local function bit is_cut_for_valid(bit [15:0] ui);
    return 32'(ui) % GROUP_UI != 0 &&
           (cut != pattern_settings::PartialFrameLengthBelowOneFrame || 32'(ui) < GROUP_UI);
  endfunction
endclass
