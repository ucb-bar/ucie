// Remote's Adapter requests LinkReset, Disabled or LinkError during a
// Retrain, from PHYRETRAIN to the last step before LINKSPEED. RDI is in Retrain
// during all of this time, so the design has to follow and respond as it does
// from Active. down_at_end_test and remote_exit_test cover the end of a Retrain
class down_in_retrain_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned PAUSE_NS_MOST = 500;
  localparam logic [3:0] MBTRAIN_CODE = 3;
  localparam logic [3:0] PHYRETRAIN_CODE = 6;

  localparam training_state_e STEPS[] = '{
      StatePhyRetrain, StateMbTrainTxSelfCal, StateMbTrainRxClkCal, StateMbTrainValTrainCenter,
      StateMbTrainValTrainVref, StateMbTrainDataTrainCenter1, StateMbTrainDataTrainVref,
      StateMbTrainRxDeskew, StateMbTrainDataTrainCenter2};

  typedef enum int {RetrainExitLinkReset, RetrainExitDisabled, RetrainExitLinkError} retrain_exit_e;

  local exit_watch watch;

  `uvm_component_utils(down_in_retrain_test)

  covergroup downs with function sample(logic [3:0] place, retrain_exit_e way,
                                        bit is_local_retrain);
    option.per_instance = 1;
    option.comment = "RDI-SM-01, the remote ends the link within a Retrain";
    request_ltsm_state: coverpoint place {
      bins phyretrain = {PHYRETRAIN_CODE};
      bins mbtrain = {MBTRAIN_CODE};
    }
    requested_rates: coverpoint way;
    whose_retrain: coverpoint is_local_retrain;
    all: cross request_ltsm_state, requested_rates;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    downs = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
  endfunction

  // Three consecutive seeds cover each request in each step
  virtual task run_stimulus();
    retrain_exit_e way;
    super.run_stimulus();
    foreach (STEPS[i]) begin
      way = retrain_exit_e'(($get_initial_random_seed() + i) % way.num());
      go_down(STEPS[i], way, $urandom_range(1));
    end
  endtask

  local task go_down(training_state_e step, retrain_exit_e way, bit is_local_retrain);
    sideband_msg_e request, answer;
    state_status_e wanted;
    case (way)
      RetrainExitLinkReset: {request, answer, wanted} = {
          SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiRspLinkReset,
          StatusLinkReset};
      RetrainExitDisabled: {request, answer, wanted} = {
          SidebandMsgLinkMgmtRdiReqDisable, SidebandMsgLinkMgmtRdiRspDisable, StatusDisabled};
      default: {request, answer, wanted} = {
          SidebandMsgLinkMgmtRdiReqLinkError, SidebandMsgLinkMgmtRdiRspLinkError,
          StatusLinkError};
    endcase
    if (is_local_retrain) request_local_retrain();
    else env.remote.request_retrain();
    wait (env.remote.status.state == step);
    #($urandom_range(PAUSE_NS_MOST) * 1ns);
    watch.start_over();
    env.remote.rdi.request_state(request);
    wait_in_time(way, request, answer, wanted, is_local_retrain);
    if (!watch.has_shown_state(wanted) || !watch.has_answered(answer))
      `uvm_error("link_down_request_in_retrain_followed", $sformatf(
          "expected %s and %s in %s, actual shown 0b%0b, response 0b%0b",
          wanted.name(), answer.name(), step.name(),
          watch.has_shown_state(wanted), watch.has_answered(answer)))
    wait (env.remote.status.state == StateReset);
    bring_up_link();
    exchange_data();
  endtask

  // Position counts at the end of the request, because the design continues
  // in the meantime
  local task wait_in_time(retrain_exit_e way, sideband_msg_e request, answer,
                          state_status_e wanted, bit is_local_retrain);
    fork
      begin
        fork
          begin
            while (!watch.was_asked(request)) @(control_vif.cb);
            downs.sample(control_vif.link_state, way, is_local_retrain);
            while (!watch.has_shown_state(wanted) ||
                   !watch.has_answered(answer)) @(control_vif.cb);
          end
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
  endtask
endclass
