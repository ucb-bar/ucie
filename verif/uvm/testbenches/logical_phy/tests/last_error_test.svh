// Errors of a pattern are in its last bits. Every UI of the length that the
// remote specified has to count, at each end position within a word and also
// for a pattern as short as one frame
class last_error_test extends every_rate_test;
  localparam int unsigned LENGTHS = 12;
  localparam bit [15:0] ALL_LENGTHS[LENGTHS] = '{
      8, 16, 24, 32, 40, 48, 56, 264, 520, 1032, 2064, 4104};
  localparam int unsigned THRESHOLDS = 3;
  localparam int unsigned TESTS = 3;
  localparam logic [3:0] MBTRAIN_CODE = 3;

  local pattern_settings of_the_remote;

  `uvm_component_utils(last_error_test)

  covergroup ends with function sample(bit [15:0] ui, int unsigned threshold);
    option.per_instance = 1;
    option.comment = "The last UI of a D2C pattern is wrong";
    length: coverpoint ui {
      bins lengths[] = {8, 16, 24, 32, 40, 48, 56, 264, 520, 1032, 2064, 4104};
    }
    allowed: coverpoint threshold {bins thresholds[] = {[0:THRESHOLDS-1]};}
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ends = new();
  endfunction

  // Seed selects the length, and 12 consecutive seeds cover all of them
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    super.adjust_config();
    of_the_remote = pattern_settings::continuous(PatternKindLfsr);
    of_the_remote.burst_ui = ALL_LENGTHS[seed % LENGTHS];
    cfg.spoiled_tests_percent = PERCENT;
    cfg.remote.aggregate_percent = 0;
    cfg.remote.error_threshold = 16'((seed + seed / LENGTHS) % THRESHOLDS);
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.post_randomize();
    ends.sample(of_the_remote.burst_ui, 32'(cfg.remote.error_threshold));
  endfunction

  // MBINIT requires 16 consecutive good Lane IDs, which don't fit into this
  // pattern
  virtual task run_stimulus();
    env.from_remote.faults.counted.are_last = 1;
    fork
      begin
        wait (env.remote.status.state == StateMbInitParam);
        wait (control_vif.link_state === MBTRAIN_CODE);
        cfg.remote.debug_settings = of_the_remote;
      end
    join_none
    super.run_stimulus();
  endtask
endclass
