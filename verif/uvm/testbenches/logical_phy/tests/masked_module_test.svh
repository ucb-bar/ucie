// Software of the local die masks each data Lane, and Valid or the clock is
// lost in the direction to the design from some rate on. The mask applies to
// data Lanes only, so the design has to report the loss, and the link ends up
// at a lower rate
class masked_module_test extends every_rate_test;
  typedef enum int {FailedLaneValid, FailedLaneClock} failed_lane_e;

  local failed_lane_e lost;

  `uvm_component_utils(masked_module_test)

  covergroup losses with function sample(failed_lane_e lost, data_rate_e from);
    option.per_instance = 1;
    option.comment = "CMP-03, what is lost while all data Lanes are masked";
    what: coverpoint lost;
    fails_from: coverpoint from {bins rates[] = {[DataRate8Gt:DataRate32Gt]};}
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    losses = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.masked_lanes = '1;
    if (cfg.maximum_rate == DataRate4Gt) cfg.maximum_rate = DataRate16Gt;
    if (cfg.remote.maximum_rate == DataRate4Gt)
      cfg.remote.maximum_rate = DataRate32Gt;
  endfunction

  // Link has to use the rate directly below the one at which the Lane
  // starts to fail
  protected virtual function void predict_link();
    channel_faults faults = env.from_remote.faults;
    super.predict_link();
    lost = failed_lane_e'($urandom_range(FailedLaneClock));
    faults.fails_from = data_rate_e'($urandom_range(32'(expected_rate),
                                                    32'(DataRate8Gt)));
    if (lost == FailedLaneValid) faults.broken.valid = 1;
    else {faults.broken.clock_p, faults.broken.clock_n} = '1;
    expected_rate = data_rate_e'(faults.fails_from - 1);
    losses.sample(lost, faults.fails_from);
    `uvm_info("lanes_lost", $sformatf("%s from %s on", lost.name(),
                                faults.fails_from.name()), UVM_LOW)
  endfunction
endclass
