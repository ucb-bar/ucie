// Trains with the phase that software set before the reset ended, and tests
// that phase in every step that centers the clock
class ucie_fixed_trainer_seq extends ucie_trainer_seq;
  `uvm_object_utils(ucie_fixed_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task train(ltsm_state_e state);
    case (state)
      LtsmStateValTrainCenter:   center_clock(state, VALID_ONLY);
      LtsmStateDataTrainCenter1,
      LtsmStateDataTrainCenter2: center_clock(state, data_and_valid());
      default:             ;
    endcase
  endtask
endclass
