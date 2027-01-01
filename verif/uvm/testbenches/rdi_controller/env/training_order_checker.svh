typedef enum int {
  TrainingOrderLinkInitNeedsOpenRdi,
  TrainingOrderLinkInitIsBringUp,
  TrainingOrderTrainErrorHoldsForRdi,
  TrainingOrderResetHasRdiDown,
  TrainingOrderLinkErrorEndsReset,
  TrainingOrderLinkErrorStopsTraining,
  TrainingOrderStatesFollowEachOther
} training_order_rule_e;

// Checks that `link_training_model` keeps the state order that is proven for
// the training state machine of the PHY. A run that breaks it shows the block a
// case that can't occur, so its result isn't valid for the block
class training_order_checker extends
    protocol_rule_checker #(training_order_rule_e);
  virtual phy_control_if phy_control_vif;

  // Set by a test that trains again with RDI still up. Our training state
  // machine never does this, so such a run shows only the robustness of the
  // block
  bit trains_with_rdi_up;

  local logic [3:0] state_before;
  local logic [3:0] status_before;
  local bit has_past;

  // Training may change its state while it receives LinkError
  localparam int unsigned HEARING_CLOCKS = 3;
  local int unsigned clocks_in_linkerror;

  `uvm_component_utils(training_order_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_control_if)::get(this, "", "vif", phy_control_vif))
      `uvm_fatal("no_interface", "no phy_control_if named vif")
  endfunction

  virtual function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    if ($test$plusargs("error=trains_with_rdi_up") &&
        !$test$plusargs("no_fault")) trains_with_rdi_up = 0;
  endfunction

  virtual function string rule_name(training_order_rule_e rule);
    return rule.name();
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(phy_control_vif.monitor_cb);
      if (phy_control_vif.monitor_cb.reset === 0 && has_past) judge_clock();
      else clocks_in_linkerror = 0;
      has_past = phy_control_vif.monitor_cb.reset === 0;
      state_before = phy_control_vif.monitor_cb.ltsm_state;
      status_before = phy_control_vif.monitor_cb.rdi_status;
    end
  endtask

  local function void judge_clock();
    logic [3:0] state = phy_control_vif.monitor_cb.ltsm_state;
    bit is_linkinit = state == link_training_model::LtsmStateLinkInit;
    if (is_linkinit && state_before != state)
      judge(TrainingOrderLinkInitNeedsOpenRdi, !(status_before inside {
          StatusLinkReset, StatusLinkError, StatusDisabled}));
    judge(TrainingOrderLinkInitIsBringUp,
          phy_control_vif.monitor_cb.is_bringing_up_rdi === is_linkinit);
    if (state_before == link_training_model::LtsmStateReset &&
        status_before == StatusLinkError)
      judge(TrainingOrderLinkErrorEndsReset,
            state == link_training_model::LtsmStateTrainError);
    if (state != state_before) begin
      judge(TrainingOrderStatesFollowEachOther, may_follow(state_before, state));
      if (clocks_in_linkerror > HEARING_CLOCKS)
        judge(TrainingOrderLinkErrorStopsTraining,
              state inside {link_training_model::LtsmStateTrainError,
                            link_training_model::LtsmStateReset});
    end
    clocks_in_linkerror = phy_control_vif.monitor_cb.rdi_status == StatusLinkError
                              ? clocks_in_linkerror + 1 : 0;
    if (state != link_training_model::LtsmStateReset || trains_with_rdi_up) return;
    judge(TrainingOrderResetHasRdiDown, !is_up(phy_control_vif.monitor_cb.rdi_status));
    if (state_before == link_training_model::LtsmStateTrainError)
      judge(TrainingOrderTrainErrorHoldsForRdi,
            !is_up(status_before) && status_before != StatusLinkError);
  endfunction

  local function bit may_follow(logic [3:0] from, logic [3:0] state);
    if (state == link_training_model::LtsmStateTrainError) return 1;
    case (from)
      link_training_model::LtsmStateTrainError:
        return state == link_training_model::LtsmStateReset;
      link_training_model::LtsmStateMbTrain:
        return state inside {link_training_model::LtsmStateLinkInit,
                             link_training_model::LtsmStatePhyRetrain};
      link_training_model::LtsmStatePhyRetrain:
        return state == link_training_model::LtsmStateMbTrain;
      default: return state == from + 1;
    endcase
  endfunction

  local function bit is_up(logic [3:0] status);
    return status inside {StatusActive, StatusActivePmnak, StatusRetrain};
  endfunction

  local function void judge(training_order_rule_e rule, bit holds);
    `AGENT_CHECK_RULE(rule, holds,
                ("expected the PHY's order, actual state %0d after %0d, %s",
                 phy_control_vif.monitor_cb.ltsm_state, state_before,
                 $sformatf("RDI in 0x%0h", status_before)))
  endfunction
endclass
