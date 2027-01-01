// Only the remote takes the link to LinkError, without a request of the local
// Adapter. RDI stays there until software clears the remote's error or the
// local Adapter requests Active
class remote_error_log_test extends link_up_test;
  localparam int unsigned EPISODES = 4;
  localparam int unsigned REST_NS_MOST = 2000;

  // Chosen for this testbench, because the spec defines no time for the exit
  localparam realtime TIME_TO_RESET = 2us;

  `uvm_component_utils(remote_error_log_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    control_vif.keeps_error_log = 1;
    for (int unsigned i = 0; i < EPISODES; i++) begin
      end_from_remote(.by_software(i % 2 == 0));
      bring_up_link();
      exchange_data();
    end
  endtask

  local task end_from_remote(bit by_software);
    rdi_state_sequence rest = rdi_state_sequence::type_id::create("rest");
    realtime least = cfg.linkerror_minimum() * logical_phy_config::CLOCK_PERIOD;
    env.remote.request_state(SidebandMsgLinkMgmtRdiReqLinkError);
    wait (rdi_vif.pl_state_sts === StatusLinkError);
    rest.goal = RequestNop;
    rest.takes_back = 1;
    rest.start(env.adapter.sequencer);
    #(2 * least + $urandom_range(REST_NS_MOST) * 1ns);
    if (rdi_vif.pl_state_sts !== StatusLinkError)
      `uvm_error("link_error_lasts",
                 "expected LinkError until somebody ends it, actual over")
    if (!by_software) leave_to_reset();
    control_vif.clear_remote_error();
    if (!by_software) return;
    #(TIME_TO_RESET);
    if (rdi_vif.pl_state_sts === StatusLinkError)
      `uvm_error("software_ends_link_error",
                 "expected Reset once the log is clear, actual LinkError")
  endtask
endclass
