// Releases one die's controller from reset without starting to train
class ucie_leave_reset_seq extends ucie_sw_seq;
  localparam string LINK_CTRL = "raw_format_enable";

  `uvm_object_utils(ucie_leave_reset_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    write_field(LINK_CTRL, "start_link_training", 0);
    write_word("ucieControllerRst", 0);
  endtask
endclass
