// Retrain in which software changes the link test register while the retrain
// runs. The link then has to leave its speed check for another retrain, and
// train again.
class ucie_changed_retrain_seq extends ucie_retrain_seq;
  localparam string TEST_CTRL = "rlt_ctrl_1_0";

  // Without the start bit no Lane is repaired, so any value can be used
  localparam int    LANE_ID   = 1;

  local bit changed;

  `uvm_object_utils(ucie_changed_retrain_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task train(ltsm_state_e state);
    super.train(state);
    if (!ask || changed || state != LtsmStateDataTrainCenter1) return;
    write_field(TEST_CTRL, "module0_lane_repair_id", LANE_ID);
    changed = 1;
  endtask
endclass
