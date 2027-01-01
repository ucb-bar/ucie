// Reads the errors of one die and clears them
class ucie_error_status_seq extends ucie_sw_seq;
  localparam string STATUS      = "uncorr_err_status";

  // Register word that also contains the severity
  localparam string CORR_WORD   = "uncorr_err_severity";
  localparam string CORR_STATUS = "corr_err_status";

  uvm_reg_data_t uncorrectable;
  uvm_reg_data_t correctable;

  `uvm_object_utils(ucie_error_status_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    read_field(STATUS, STATUS, uncorrectable);
    write_field(STATUS, STATUS, uncorrectable);
    read_field(CORR_WORD, CORR_STATUS, correctable);
    write_field(CORR_WORD, CORR_STATUS, correctable);

    // End of the run counts every error that a die had
    log.uncorrectable |= uncorrectable;
    log.correctable   |= correctable;
  endtask
endclass
