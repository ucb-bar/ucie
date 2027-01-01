// Smallest trainer that can bring the link up. It centers the clock once,
// with the data running, and ends every other step without a test.
class ucie_basic_trainer_seq extends ucie_trainer_seq;
  `uvm_object_utils(ucie_basic_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task train(ltsm_state_e state);
    if (state == LtsmStateDataTrainCenter1) center_clock(state, data_and_valid());
  endtask
endclass
