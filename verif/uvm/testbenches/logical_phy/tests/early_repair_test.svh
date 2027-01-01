// Software selects a Lane before the first training, in which only the remote
// detects failing Lanes. "Apply Lane repair for this logical transmit Lane id
// at the next Retrain cycle", so in this training the design still has to
// report all of its Lanes as functional. The remote's report determines the
// width, and the Lane selected by software takes effect at the following
// Retrain
class early_repair_test extends software_repair_test;
  localparam int unsigned HALVES = 2;
  localparam int unsigned RATE_CHOICES = 4;

  local int unsigned failing_half;
  local int unsigned named_half;

  `uvm_component_utils(early_repair_test)

  covergroup early_repairs with function sample(bit failing, bit named,
                                                bit is_x8);
    option.per_instance = 1;
    option.comment = "a Lane named before the first training";
    failing_half: coverpoint failing;
    named_half: coverpoint named;
    module_is_x8: coverpoint is_x8;
    all: cross failing_half, named_half, module_is_x8;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    early_repairs = new();
  endfunction

  // Eight consecutive seeds cover all combinations
  local function int unsigned seed();
    return $get_initial_random_seed();
  endfunction

  // Lanes fail only above the lowest rate, because MBINIT would disable
  // them otherwise
  protected virtual function void adjust_config();
    super.adjust_config();
    failing_half = seed() % HALVES;
    named_half = seed() / HALVES % HALVES;
    {cfg.is_x8, cfg.remote.is_x8} = seed() / HALVES / HALVES % 2 == 0 ? 2'b00 :
                                    2'($urandom_range(3, 1));
    if (cfg.maximum_rate == DataRate4Gt)
      cfg.maximum_rate = data_rate_e'(DataRate8Gt +
                                      $urandom_range(RATE_CHOICES - 1));
    if (cfg.remote.maximum_rate == DataRate4Gt)
      cfg.remote.maximum_rate = DataRate12Gt;
  endfunction

  virtual task run_stimulus();
    channel_faults faults = env.from_remote.faults;
    int unsigned half = (is_x8() ? HALF_LANES : DATA_LANES) / 2;
    int unsigned lane = named_half * half + $urandom_range(half - 1);
    predict_link();
    faults.module_lanes = 2 * half;
    faults.fails_from = common_rate();
    faults.broken.data[failing_half * half + $urandom_range(half - 1)] = 1;
    expected_width = settle_width(
        map_of_working_lanes(~faults.broken.data, full_map(), is_x8()),
        full_map(), full_map(), FOLLOWS_IN_THE_END);
    early_repairs.sample(failing_half, named_half, is_x8());
    `uvm_info("early_repair", $sformatf("Lane %0d, failing %04h", lane,
                                        faults.broken.data), UVM_LOW)
    request_repair(lane);
    testbench_clock_vif.apply_reset();
    fork
      begin
        fork
          clear_busy();
        join_none
        start_training();
        bring_up_link();
        check_link();
        exchange_data();
        if (control_vif.is_runtime_test_busy !== 1)
          `uvm_error("repair_waits_for_remote", $sformatf(
              "expected Busy until the first Retrain, actual 0b%b",
              control_vif.is_runtime_test_busy))
        retrain_for(lane, .remote_may_join(0));
        disable fork;
      end
    join
  endtask
endclass
