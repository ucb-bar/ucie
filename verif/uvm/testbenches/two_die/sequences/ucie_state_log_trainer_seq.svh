// Basic trainer, which also reads the state record during the whole
// training. The record has to follow the state machine, with or without an
// error.
class ucie_state_log_trainer_seq extends ucie_basic_trainer_seq;
  // One read, with the steps on the wires before and after it
  typedef struct {
    logic [7:0] state;
    int         first;
    int         last;
  } reading_t;

  local reading_t readings [$];

  // Steps of the link that the last reset ended. The record is empty after the
  // reset, so none of them matches a read any more.
  local int       old_steps;

  `uvm_object_utils(ucie_state_log_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    while (old_steps < log.steps.size() &&
           log.steps[old_steps].start < log.reset_time) old_steps++;
    super.body();
    check_readings();
  endtask

  virtual task observe();
    uvm_reg_data_t word;
    reading_t      reading;
    reading.first = log.steps.size() - 1;
    read_word(STATE_LOG, word);
    reading.last = log.steps.size() - 1;
    reading.state = field_of(word, STATE_LOG, "err_log0_state_n_m0");
    readings.push_back(reading);
  endtask

  // First message of a step can come late in it, so the state machine may
  // be one step ahead of the wires
  local function bit fits(reading_t reading);
    if (reading.first < old_steps && reading.state == LtsmStateReset) return 1;
    for (int i = reading.first; i <= reading.last + 1; i++) begin
      if (i < old_steps || i >= log.steps.size()) continue;
      if (reading.state == log.steps[i].state) return 1;

      // These two steps have no message of their own
      if (log.steps[i].state == LtsmStateActive && reading.state == LtsmStateLinkInit)
        return 1;
      if (log.steps[i].state == LtsmStateTrainError && reading.state == LtsmStateReset)
        return 1;
    end
    return 0;
  endfunction

  local function void check_readings();
    int failed_tests = 0, worst = -1;
    foreach (readings[i])
      if (!fits(readings[i])) begin
        if (worst < 0) worst = i;
        failed_tests++;
      end
    `uvm_info("state_record", $sformatf("%s, %0d of %0d reads follow training",
      log.get_name(), readings.size() - failed_tests, readings.size()), UVM_LOW)
    if (failed_tests == 0) return;
    `uvm_error("state_record", $sformatf(
      "expected %s in %s, actual 0x%0h, and %0d of %0d reads are wrong",
      readings[worst].first < old_steps ? "RESET" :
      log.steps[readings[worst].first].state.name(), log.get_name(),
      readings[worst].state, failed_tests, readings.size()))
  endfunction
endclass
