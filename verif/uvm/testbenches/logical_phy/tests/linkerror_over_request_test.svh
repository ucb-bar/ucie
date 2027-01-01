// The remote requests LinkError while another request of its RDI has no
// response yet. Only one request may be pending, so a compliant remote waits.
// The design has to tolerate this regardless. RDI enters LinkError, and the
// link comes up again after that
class linkerror_over_request_test extends link_up_test;
  localparam int unsigned KINDS = 4;

  // Spec defines no time from the request to RDI's reaction
  localparam realtime LONGEST_WAY = 2us;

  local sideband_cut_watch messages;

  `uvm_component_utils(linkerror_over_request_test)

  covergroup crossings with function sample(sideband_msg_e open);
    option.per_instance = 1;
    option.comment = "the remote's request that LinkError came on top of";
    first: coverpoint open {
      bins down[] = {SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable};
      bins sleep[] = {SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    crossings = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    messages = sideband_cut_watch::type_id::create("messages", this);
    expected_fault_catcher::allow("sideband_link_one_link_request_open",
                               "SidebandDirectionFromRemote*LinkMgmt.RDI.Req.LinkError*");
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.packet_port.connect(messages.analysis_export);
  endfunction

  virtual task run_stimulus();
    sideband_msg_e kinds[KINDS] = '{
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable,
        SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2};
    super.run_stimulus();
    kinds.shuffle();
    foreach (kinds[i]) begin
      end_finished(kinds[i]);
      bring_up_link();
      exchange_data();
    end
  endtask

  local task end_finished(sideband_msg_e first);
    fork
      env.remote.request_state(first);
    join_none
    do @(messages.has_message);
    while (messages.last.message != first);
    crossings.sample(first);
    env.remote.messages.send(SidebandMsgLinkMgmtRdiReqLinkError);
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError);
          #(LONGEST_WAY);
        join_any
        disable fork;
      end
    join
    `uvm_info("link_error_exited", $sformatf("over %s: RDI %0h, the design's state %0d",
        first.name(), rdi_vif.pl_state_sts, control_vif.link_state), UVM_LOW)
    if (rdi_vif.pl_state_sts !== StatusLinkError)
      `uvm_error("linkerror_over_request", $sformatf(
          "expected RDI in LinkError after the remote's request, actual %0h",
          rdi_vif.pl_state_sts))
    wait (env.remote.status.state == StateReset);
  endtask
endclass
