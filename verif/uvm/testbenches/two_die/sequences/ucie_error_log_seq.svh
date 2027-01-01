// Checks one die's state record after a training that ended in an error. The
// record has to contain the error state directly after the failed step.
class ucie_error_log_seq extends ucie_state_log_seq;
  // State machine can enter the error state some time after the last
  // message
  localparam int RECORD_POLLS = 64;

  `uvm_object_utils(ucie_error_log_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task check_states();
    ltsm_state_e failed      = failed_step();
    int          field_index = -1;
    for (int i = 0; i < RECORD_POLLS && field_index < 0; i++) begin
      read_record();
      foreach (FIELDS[f]) if (field_index < 0 && states[f] == LtsmStateTrainError) field_index = f;
    end
    if (field_index < 0 || field_index == $size(FIELDS) - 1 || states[field_index+1] != failed)
      `uvm_error("state_log_error", $sformatf(
        "expected TRAINERROR with %s after it in %s, actual %s",
        failed.name(), log.get_name(), text(states)))
  endtask

  // Returns the last step that the wires showed before the error
  local function ltsm_state_e failed_step();
    for (int i = log.steps.size() - 1; i > 0; i--)
      if (log.steps[i].state == LtsmStateTrainError) return log.steps[i-1].state;
    `uvm_error("no_trainerror", {log.get_name(), " never ended in an error"})
    return LtsmStateTrainError;
  endfunction
endclass
