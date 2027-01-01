// RDI leaves LinkError only if the local Adapter requests Active or if software
// cleared the error that caused it. The remote's request is the only cause
// whose log bit reaches the PHY. Neither reason counts while the local Adapter
// still asserts `lp_linkerror`, because the design has to "stay there as long
// as lp_linkerror=1"
class linkerror_end_checker extends uvm_subscriber #(layer_event);
  int unsigned ends_by_adapter;
  int unsigned ends_by_software;

  local virtual control_if control_vif;
  local bit has_remote_requested;
  local bit was_cleared;

  `uvm_component_utils(linkerror_end_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  // Remote's request may arrive before RDI shows LinkError
  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(posedge control_vif.remote_error_logged);
        has_remote_requested = 1;
        was_cleared = 0;
      end
      forever begin
        @(negedge control_vif.remote_error_logged);
        was_cleared = 1;
      end
    join
  endtask

  virtual function void write(layer_event t);
    if (t.kind != LayerEventStatusChanged ||
        t.past.pl_state_sts !== StatusLinkError) return;
    if (control_vif.reset === 0) judge(t);
    has_remote_requested = 0;
    was_cleared = 0;
  endfunction

  local function void judge(layer_event t);
    judging_log::note(get_name());
    if (t.past.lp_linkerror !== 0)
      `uvm_error("link_error_lasts", $sformatf(
          "expected LinkError as long as lp_linkerror is 1, actual %s",
          t.convert2string()))
    else if (t.past.lp_state_req === RequestActive) ends_by_adapter++;
    else if (has_remote_requested && was_cleared) ends_by_software++;
    else
      `uvm_error("link_error_lasts", $sformatf(
          {"expected LinkError until the local Adapter requests Active or software ",
           "clears the remote's error, actual %s with the log at 0b%b"},
          t.convert2string(), control_vif.remote_error_logged))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("link_error_ends", $sformatf("%0d by the local Adapter, %0d by software",
                                          ends_by_adapter, ends_by_software),
              UVM_LOW)
  endfunction
endclass
