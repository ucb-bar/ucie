// Remote refuses a PM request, and the Adapter takes some time before it
// requests Active again. Meanwhile one of the dies, the PHY or a reset moves
// RDI to another state. The link must return to Active
class rdi_refused_sleep_exit_test extends rdi_controller_test;
  typedef enum int {
    DisturbanceRemoteSleeps, DisturbanceRemoteRetrains, DisturbanceRemoteLinkReset,
    DisturbanceRemoteDisables,
    DisturbanceRemoteLinkError,
    DisturbanceAdapterLinkError, DisturbancePhyRetrains, DisturbancePhyFails, DisturbanceDomainReset
  } disturbance_e;

  localparam int unsigned ROUNDS = 14;
  localparam int unsigned STAY_MOST = 800;
  localparam int unsigned DELAY_MOST = 300;

  `uvm_component_utils(rdi_refused_sleep_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    adapter_cfg.refusal_delay.set_range(0, STAY_MOST);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (ROUNDS) begin
      ask_adapter_for(RequestActive);

      // Ends with the refusal, or with a link that fails earlier
      ask_adapter_for($urandom_range(1) ? RequestL1 : RequestL2);
      wait_a_while();
      disturb();
    end
    ask_adapter_for(RequestActive);
    #DRAIN_TIME;
  endtask

  local task disturb();
    disturbance_e disturbance = disturbance_e'(
        $urandom_range(int'(DisturbanceDomainReset)));
    `uvm_info("disturbed", $sformatf(
        "%s in %s", disturbance.name(),
        layer_types_pkg::status_name(env.m_rdi_agent.link.status)), UVM_MEDIUM)
    case (disturbance)
      DisturbanceRemoteSleeps:
        remote.ask_from_active($urandom_range(1) ? SidebandMsgLinkMgmtRdiReqL1
                                                 : SidebandMsgLinkMgmtRdiReqL2);
      DisturbanceRemoteRetrains:   remote.ask_from_active(SidebandMsgLinkMgmtRdiReqRetrain);
      DisturbanceRemoteLinkReset:  remote.ask_from_active(SidebandMsgLinkMgmtRdiReqLinkReset);
      DisturbanceRemoteDisables:   remote.ask_from_active(SidebandMsgLinkMgmtRdiReqDisable);
      DisturbanceRemoteLinkError:  remote.ask_from_active(SidebandMsgLinkMgmtRdiReqLinkError);
      DisturbanceAdapterLinkError: raise_link_error();
      DisturbancePhyRetrains:      env.training.ask_for_retrain();
      DisturbancePhyFails:         env.training.report_failure();
      default:                     clock_reset_vif.apply_reset();
    endcase
  endtask

  local task raise_link_error();
    layer_link_error_sequence failure =
        layer_link_error_sequence::type_id::create("failure");
    failure.start(env.m_rdi_agent.sequencer);
  endtask

  local task wait_a_while();
    repeat ($urandom_range(DELAY_MOST)) @(posedge clock_reset_vif.clock);
  endtask
endclass
