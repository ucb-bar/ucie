// Software of the local die excludes some Lanes from the comparison. Regardless
// of their errors, these Lanes have to pass and must not add to the aggregate
// count
class masked_lanes_test extends comparison_mode_test;
  `uvm_component_utils(masked_lanes_test)

  covergroup masks with function sample(bit is_failed_at_remote);
    option.per_instance = 1;
    option.comment = "Lanes masked in the design that aren't reported to the remote";
    dead_for_remote: coverpoint is_failed_at_remote;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    masks = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    do cfg.masked_lanes = lane_set_t'($urandom);
    while (cfg.masked_lanes inside {'0, '1});
  endfunction

  // Failed Lane that is masked would stay part of the link in the direction
  // to the design. In the direction to the remote the mask has no effect, and
  // the link disables the Lane
  protected virtual function void choose_failing_lanes();
    if ($urandom_range(1))
      local_failing_lanes = draw_lanes_in_one_half() & cfg.masked_lanes;
    `uvm_info("lane_failed_at_remote", $sformatf("%04h of the masked %04h",
        local_failing_lanes, cfg.masked_lanes), UVM_LOW)
    masks.sample(local_failing_lanes != 0);
  endfunction

  // Mask uses the Lane numbers of the module, and only the wires have
  // another order
  protected virtual function void set_up_wires(channel_faults faults,
                                               lane_set_t failing);
    super.set_up_wires(faults, failing);
    faults.is_reversed = 0;
  endfunction
endclass
