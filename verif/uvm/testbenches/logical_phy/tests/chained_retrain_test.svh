// Software of either die changes a setting for link tests while the link is in
// a Retrain. The training has to return to PHYRETRAIN and then complete
class chained_retrain_test extends retrain_test;
  localparam int unsigned CHAINED_PERCENT = 40;

  `uvm_component_utils(chained_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.chained_retrain_percent = CHAINED_PERCENT;
  endfunction

  protected virtual task retrain();
    fork
      super.retrain();
      if (happens(CHAINED_PERCENT)) change_setting();
    join
  endtask

  // Change stays valid until the training has returned to PHYRETRAIN
  local task change_setting();
    wait (env.remote.status.state == StatePhyRetrain);
    wait (env.remote.status.state == StateMbTrainRxClkCal);
    control_vif.cb.has_runtime_change <= 1;
    wait (env.remote.status.state inside {StatePhyRetrain, StateLinkInit, StateTrainError});
    if (env.remote.status.state != StatePhyRetrain)
      `uvm_error("change_applied", $sformatf(
          "expected PHYRETRAIN again for software's change, actual %s",
          env.remote.status.state.name()))
    control_vif.cb.has_runtime_change <= 0;
  endtask
endclass
