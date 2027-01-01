// Sets which uncorrectable errors one die masks for its Protocol Layer
class ucie_error_mask_seq extends ucie_sw_seq;
  // Register word that also contains the status
  localparam string WORD = "uncorr_err_status";
  localparam string MASK = "uncorr_err_mask";

  uvm_reg_data_t mask;

  `uvm_object_utils(ucie_error_mask_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    write_field(WORD, MASK, mask);
  endtask
endclass
