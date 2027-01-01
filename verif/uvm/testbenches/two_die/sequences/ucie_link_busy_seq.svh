// Reads whether a die is still processing a retrain request of software
class ucie_link_busy_seq extends ucie_sw_seq;
  localparam string TEST_STS = "runtime_link_test_busy";

  uvm_reg_data_t value;

  `uvm_object_utils(ucie_link_busy_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    read_field(TEST_STS, TEST_STS, value);
  endtask
endclass
