// Software of one die aborts the current training
class ucie_give_up_seq extends ucie_sw_seq;
  `uvm_object_utils(ucie_give_up_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    pulse_field("train_ctrl_finish", "train_ctrl_fail");
  endtask
endclass
