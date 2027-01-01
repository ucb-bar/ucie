// Exits of each training state that the remote took
class training_path_coverage extends uvm_subscriber #(training_state_e);
  local training_state_e last = StateReset;

  `uvm_component_utils(training_path_coverage)

  covergroup paths with function sample(training_state_e from,
                                        training_state_e to);
    option.per_instance = 1;
    option.comment = "LTSM-01 the moves of the training";
    states: coverpoint to {
      option.comment = "MBI-GEN-01, MBTRAIN-01";
    }
    errors: coverpoint from iff (to == StateTrainError) {
      option.comment = "LTSM-02, TRAINERROR-03 an end in any state";
      bins state[] = {[StateSbInit:StatePhyRetrain]};
    }
    from_linkspeed: coverpoint to iff (from == StateMbTrainLinkSpeed) {
      option.comment = "MBTRAIN-18, MBTRAIN-20, MBTRAIN-21, MBTRAIN-27";
      bins state[] = {StateMbTrainSpeedIdle, StateMbTrainRepair, StateLinkInit, StatePhyRetrain};
    }
    from_retrain: coverpoint to iff (from == StatePhyRetrain) {
      option.comment = "PHYRETRAIN-08";
      bins state[] = {StateMbTrainTxSelfCal, StateMbTrainSpeedIdle, StateMbTrainRepair};
    }
    to_selfcal: coverpoint from iff (to == StateMbTrainTxSelfCal) {
      option.comment = "MBTRAIN-32, PHYRETRAIN-08";
      bins state[] = {StateMbTrainSpeedIdle, StateMbTrainRepair, StatePhyRetrain};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    paths = new();
  endfunction

  virtual function void write(training_state_e t);
    paths.sample(last, t);
    last = t;
  endfunction
endclass
