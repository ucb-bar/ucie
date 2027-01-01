// Inverts a few UI of the design's Valid in each test of LINKSPEED from some
// rate on. They exceed the threshold, and the frames are still detected, so the
// data Lanes pass
class own_valid_spoiler extends uvm_subscriber #(sideband_packet);
  localparam int unsigned FAR_OVER = 8;
  localparam int unsigned ALL_PASS_BIT = 4;
  localparam int unsigned VALID_PASS_BIT = 5;

  remote_link_status status;
  counted_errors counted;
  data_rate_e from_rate;

  // Dies that requested a free-running clock
  bit [1:0] running_clocks;

  // Results with a bad Valid and good Lanes. The remote may or may not include
  // Valid in the bit for all Lanes
  int unsigned results_alone;

  `uvm_component_utils(own_valid_spoiler)

  covergroup results with function sample(bit [1:0] clocks, bit counts_valid);
    option.per_instance = 1;
    option.comment = "LINKSPEED, Valid fails alone";
    clock: coverpoint clocks {
      bins gated = {0};
      bins one_side = {1, 2};
      bins running = {3};
    }
    remote: coverpoint counts_valid;
    both: cross clock, remote;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    results = new();
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionToRemote) case (t.message)
      SidebandMsgStartTxInitDToCPointTestReq: plan(t);
      SidebandMsgTxInitDToCResultsReq: counted.disarm();

      // Design's next pattern is for a test of the remote or a sweep
      SidebandMsgStartTxInitDToCEyeSweepReq, SidebandMsgStartRxInitDToCPointTestResp,
      SidebandMsgStartRxInitDToCEyeSweepResp: counted.clear();
      default: ;
    endcase
    else if (t.message == SidebandMsgTxInitDToCResultsResp &&
             !counted.is_empty() && !t.message_info[VALID_PASS_BIT] &&
             t.data[DATA_LANES-1:0] == '1) begin
      results_alone++;
      results.sample(running_clocks, !t.message_info[ALL_PASS_BIT]);
    end
  endfunction

  local function void plan(sideband_packet t);
    pattern_settings settings =
        pattern_settings::from_message(t.message_info, t.data, 0);
    counted.clear();
    if (status.state != StateMbTrainLinkSpeed || status.rate < from_rate) return;
    counted.plan_valid_inside(settings, 32'(settings.error_threshold) +
                                        $urandom_range(FAR_OVER, 1));
    counted.arm();
  endfunction
endclass

// Design's Valid has a few errors in the direction to the remote from some
// rate on. The remote's results report this while its Lanes pass, and the link
// ends up at a lower rate
class own_valid_rate_test extends every_rate_test;
  local own_valid_spoiler spoiler;

  `uvm_component_utils(own_valid_rate_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    if (cfg.maximum_rate == DataRate4Gt) cfg.maximum_rate = DataRate16Gt;
    if (cfg.remote.maximum_rate == DataRate4Gt)
      cfg.remote.maximum_rate = DataRate32Gt;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    spoiler = own_valid_spoiler::type_id::create("spoiler", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    spoiler.status = env.remote.status;
    spoiler.counted = env.to_remote.faults.counted;
    env.sideband.packet_port.connect(spoiler.analysis_export);
  endfunction

  protected virtual function void predict_link();
    super.predict_link();
    spoiler.running_clocks = {cfg.requests_running_clock,
                              cfg.remote.requests_running_clock};
    spoiler.from_rate = data_rate_e'($urandom_range(32'(expected_rate),
                                                    32'(DataRate8Gt)));
    expected_rate = data_rate_e'(spoiler.from_rate - 1);
    `uvm_info("local_loss", {"Valid from ", spoiler.from_rate.name(), " on"},
              UVM_LOW)
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    `uvm_info("valid_errors_only", $sformatf("%0d results", spoiler.results_alone),
              UVM_LOW)
    if (spoiler.results_alone == 0)
      `uvm_error("only_valid_fails",
                 "expected a result with good Lanes and a bad Valid, actual 0")
  endfunction
endclass
