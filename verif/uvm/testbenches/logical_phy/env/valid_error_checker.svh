// pl_error reports a Valid group that isn't a frame to the Adapter. The link
// recovers from a false report, so only this checker detects one
class valid_error_checker extends uvm_subscriber #(layer_event);
  virtual rdi_if rdi_vif;

  // Broken frames that the remote sent intentionally and that aren't reported
  // yet
  int unsigned corrupted_frames;

  int unsigned entries_into_active;
  int unsigned errors_seen;

  local bit was_high;

  `uvm_component_utils(valid_error_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual function void write(layer_event t);
    if (t.kind == LayerEventStatusChanged && is_active(t.now.pl_state_sts) &&
        !is_active(t.past.pl_state_sts)) entries_into_active++;
  endfunction

  // Pin belongs to the receive clock and isn't defined while that clock is
  // stopped
  virtual task run_phase(uvm_phase phase);
    forever begin
      @(rdi_vif.monitor_receive_cb);
      judge(rdi_vif.monitor_receive_cb.pins.pl_error);
    end
  endtask

  local function void judge(logic error);
    if (error === 1 && !was_high) begin
      judging_log::note(get_name());
      errors_seen++;
      if (corrupted_frames > 0) corrupted_frames = 0;
      else
        `uvm_error("valid_error_has_cause",
                   "expected no pl_error as every frame was right, actual one")
    end
    was_high = error === 1;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("active_entries", $sformatf("%0d", entries_into_active), UVM_LOW)
  endfunction
endclass
