// Reads the error status of one die after a training and traffic without a
// fault. No error may be reported without a cause.
class ucie_no_errors_seq extends ucie_sw_seq;
  localparam string SB_FAULTS   = "sb_fault_route_adapter";
  localparam string STATE_LOG   = "err_log0_state_n_m0";
  localparam string OLDER_LOG   = "err_log1_state_nm3_m0";
  localparam string UNCORRECTED = "uncorr_err_status";
  localparam string LINK_CTRL   = "raw_format_enable";

  `uvm_object_utils(ucie_no_errors_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  // Every bit of the first word is a separate fault
  task body();
    uvm_reg_data_t faults;
    read_word(SB_FAULTS, faults);
    judge("sideband faults", 0, faults);

    // Both remain set until software clears them, so they also show an earlier
    // failed try
    if (log.visits(LtsmStateTrainError) == 0) begin
      check(UNCORRECTED, UNCORRECTED, 0);
      check(OLDER_LOG, "err_log1_flags_m0", 0);
    end
    check(STATE_LOG, STATE_LOG, LtsmStateActive);
    check(LINK_CTRL, "link_status", 1);
    check(LINK_CTRL, "link_training", 0);
    check(LINK_CTRL, "start_link_training", 0);
  endtask

  local task check(string word, string field, uvm_reg_data_t expected);
    uvm_reg_data_t value;
    read_field(word, field, value);
    judge(field, expected, value);
  endtask

  local function void judge(
    string description, uvm_reg_data_t expected, uvm_reg_data_t value
  );
    if (value != expected)
      `uvm_error("false_alarm", $sformatf(
        "expected 0x%0h for %s on %s with a link that works, actual 0x%0h", expected,
        description, log.get_name(), value))
  endfunction
endclass
