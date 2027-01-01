// {RECAL.track tx adjust resp} has a separate Stall code, which the shared
// checker doesn't support. Each Stall of the remote excuses one response after
// it
class stalled_adjustment_catcher extends uvm_report_catcher;
  remote_recalibration recalibration;

  int unsigned reports_excused;

  `uvm_object_utils(stalled_adjustment_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    if (get_severity() != UVM_ERROR ||
        get_id() != "sideband_link_response_has_request" ||
        !uvm_is_match("SidebandDirectionFromRemote*RECAL.track tx adjust resp*",
                      get_message()) ||
        reports_excused >= recalibration.stalls_sent)
      return THROW;
    reports_excused++;
    set_severity(UVM_INFO);
    set_id("EXCUSED");
    return THROW;
  endfunction
endclass
