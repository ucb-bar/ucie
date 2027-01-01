// Reads whether a die still has a retrain request pending
class ucie_retrain_bit_seq extends ucie_sw_seq;
  bit asks;

  `uvm_object_utils(ucie_retrain_bit_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t value;
    read_field("raw_format_enable", "retrain_link", value);
    asks = value[0];
  endtask
endclass
