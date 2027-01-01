// Each burst that the design sends runs at the rate that the training selected
class mainband_rate_checker extends uvm_subscriber #(mainband_slice);
  remote_link_status status;

  int unsigned bursts_checked;

  local bit was_valid;

  // Each state is reported once
  local training_state_e reported_state;
  local bit is_reported;

  `uvm_component_utils(mainband_rate_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(mainband_slice t);
    bit has_valid = 0;
    if (t.drives.valid)
      foreach (t.levels[ui]) has_valid |= t.levels[ui].valid;
    if (has_valid && !was_valid && has_known_rate()) judge(t.rate);
    was_valid = has_valid;
  endfunction

  local function bit has_known_rate();
    return status.state inside {[StateMbInitRepairVal:StateMbTrainDataVref],
                                [StateMbTrainValTrainCenter:StateMbTrainLinkSpeed],
                                StateActive};
  endfunction

  local function void judge(data_rate_e rate);
    judging_log::note(get_name());
    bursts_checked++;
    if (status.state != reported_state) is_reported = 0;
    if (rate == status.rate || is_reported) return;
    reported_state = status.state;
    is_reported = 1;
    `uvm_error("rate_as_trained", $sformatf(
        "in %s expected %s, actual %s", status.state.name(),
        status.rate.name(), rate.name()))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("burst_rates_summary", $sformatf("%0d checked", bursts_checked), UVM_LOW)
  endfunction
endclass
