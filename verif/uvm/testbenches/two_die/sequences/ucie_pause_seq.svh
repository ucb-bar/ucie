// Sets the state in which a training has to stop, and the bit whose rising edge
// resumes it
class ucie_pause_seq extends ucie_sw_seq;
  localparam string WORD = "phy_status_rsvd_2_0";

  logic [2:0] place;
  bit         resume;

  `uvm_object_utils(ucie_pause_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    write_field(WORD, "init_control", place);
    write_field(WORD, "resume_training", resume);
  endtask
endclass
