// Software of the local die requests eight Lanes of a module with sixteen. Only
// the Lane code informs the remote, so the design reports its lower half, with
// all Lanes good or with some failing ones in the upper half of either
// direction
class target_width_test extends width_test;
  `uvm_component_utils(target_width_test)

  covergroup targets with function sample(bit local_fails, bit remote_fails);
    option.per_instance = 1;
    option.comment = "UCIe Link Control, Target Link Width x8";
    to_remote: coverpoint local_fails;
    from_remote: coverpoint remote_fails;
    both: cross to_remote, from_remote;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    targets = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.is_x8 = 0;
    cfg.remote.is_x8 = 0;

    // For a module with eight Lanes x8 is the full width
    cfg.target_width =
        logical_phy_config::IS_X8_MODULE ? LaneMapAll : LaneMapLowerHalf;
  endfunction

  protected virtual function void choose_failing_lanes();
    if ($urandom_range(1)) local_failing_lanes = draw_lanes_in_half(1);
    if ($urandom_range(1)) remote_failing = draw_lanes_in_half(1);
    targets.sample(local_failing_lanes != 0, remote_failing != 0);
  endfunction

  protected virtual function void predict_link();
    super.predict_link();
    if (logical_phy_config::IS_X8_MODULE) return;
    expected_width = settle_width(
        map_of_working_lanes(~remote_failing, full_map(), 0), LaneMapLowerHalf,
        full_map(), FOLLOWS_IN_THE_END);
  endfunction
endclass
