// Reads one die's record of the last four training states and compares it with
// the states in which every link comes up
class ucie_state_log_seq extends ucie_sw_seq;
  // Newest first
  localparam ltsm_state_e LAST_STATES [4] = '{
    LtsmStateActive, LtsmStateLinkInit, LtsmStateLinkSpeed, LtsmStateDataTrainCenter2};
  localparam string WORDS [4] = '{
    "err_log0_state_n_m0", "err_log0_state_n_m0", "err_log0_state_n_m0",
    "err_log1_state_nm3_m0"};
  localparam string FIELDS [4] = '{
    "err_log0_state_n_m0", "err_log0_state_nm1_m0", "err_log0_state_nm2_m0",
    "err_log1_state_nm3_m0"};

  typedef logic [3:0][7:0] record_t;

  // Last record read
  record_t states;

  `uvm_object_utils(ucie_state_log_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    check_states();
    check_link_reset();
  endtask

  virtual task check_states();
    read_record();
    foreach (FIELDS[i])
      if (states[i] != LAST_STATES[i])
        `uvm_error("state_log_order", $sformatf(
          "expected %s in %s of %s, actual 0x%0h",
          LAST_STATES[i].name(), FIELDS[i], log.get_name(), states[i]))
  endtask

  // Newest state first, as the registers list them
  static function string text(record_t states);
    return $sformatf("%h %h %h %h", states[0], states[1], states[2],
                     states[3]);
  endfunction

  task read_record();
    uvm_reg_data_t value;
    foreach (FIELDS[i]) begin
      read_field(WORDS[i], FIELDS[i], value);
      states[i] = value;
    end
  endtask

  // Record is sticky, but for Streaming the spec only recommends that it is
  // kept after the link ends, so a loss is reported and doesn't fail the run
  local task check_link_reset();
    record_t had = states;
    if (had == '0)
      `uvm_error("link_reset_case", {log.get_name(),
        " had an empty record, so the link reset isn't tested"})
    log.note_reset();
    write_word("ucieLinkReset", 1);
    write_word("ucieLinkReset", 0);
    read_record();
    `uvm_info("state_log_value", $sformatf(
      "%s read %s before a link reset and %s after", log.get_name(),
      text(had), text(states)), UVM_LOW)
  endtask
endclass
