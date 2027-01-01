// Remote's LinkReset or Disabled overtakes the design's Active request, and
// then one die also reports an error. LinkError is correct in place of the
// requested state, so the rule for overtaken requests doesn't apply
class overtaken_error_test extends overtaken_active_test;
  localparam int unsigned REPORT_NS_MOST = 4000;

  `uvm_component_utils(overtaken_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual task follow_up();
    #($urandom_range(REPORT_NS_MOST, 1000) * 1ns);
    end_by($urandom_range(1) ? OvertakingEventLocalLinkError : OvertakingEventRemoteLinkError);
  endtask

  protected virtual function bit is_followed_up();
    return 1;
  endfunction
endclass
