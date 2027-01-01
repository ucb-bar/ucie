typedef enum int {
  LinkErrorCauseAdapterRequestFollowed,
  LinkErrorCausePhyFailureFollowed
} linkerror_cause_e;

// "The lower layer enters LinkError state when directed by an lp_linkerror
// signal or due to Internal LinkError conditions". This holds in every state,
// with or without an open request. Another checker covers the remote's request
class linkerror_cause_checker extends
    protocol_rule_checker #(linkerror_cause_e);
  virtual phy_control_if phy_control_vif;
  virtual rdi_if rdi_vif;

  // Spec gives no time limit, so this is a limit of the testbench. It
  // covers the flops of the block and counts only clocks in which the block
  // waits for no other response
  localparam int unsigned OWN_CLOCKS = 4;

  // Longer than the slowest gate, so a gate that never closes is an error
  localparam int unsigned ALL_CLOCKS = 12000;

  local bit is_owed[linkerror_cause_e];
  local bit was_up[linkerror_cause_e];
  local int unsigned own_clocks[linkerror_cause_e];
  local int unsigned all_clocks[linkerror_cause_e];
  local logic [3:0] state_before[linkerror_cause_e];

  `uvm_component_utils(linkerror_cause_checker)

  // Both causes count in every state, also as a pulse of one clock
  covergroup orders with function sample(linkerror_cause_e cause,
                                         logic [3:0] state, bit is_pulse,
                                         bit has_waited);
    option.per_instance = 1;
    option.comment = "LinkError ordered in each state";
    from: coverpoint state {
      bins in_reset = {StatusReset};
      bins in_active = {StatusActive, StatusActivePmnak};
      bins in_retrain = {StatusRetrain};
      bins in_linkreset = {StatusLinkReset};
      bins in_disabled = {StatusDisabled};
    }
    ordered: coverpoint cause;
    pulse: coverpoint is_pulse;
    waited: coverpoint has_waited;
    each_order: cross ordered, from;
    pulse_in_state: cross from, pulse iff (cause == LinkErrorCauseAdapterRequestFollowed);
    judged_after_wait: cross ordered, waited;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    orders = new();
  endfunction

  virtual function string rule_name(linkerror_cause_e rule);
    return rule.name();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_control_if)::get(this, "", "vif", phy_control_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "rdi_vif", rdi_vif))
      `uvm_fatal("no_interface", "an interface is missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(phy_control_vif.monitor_cb);
      if (phy_control_vif.monitor_cb.reset !== 0) begin
        is_owed.delete();
        was_up.delete();
        continue;
      end
      follow(LinkErrorCauseAdapterRequestFollowed,
             rdi_vif.monitor_cb.pins.lp_linkerror === 1);
      follow(LinkErrorCausePhyFailureFollowed, phy_control_vif.monitor_cb.link_error_asked === 1);
    end
  endtask

  // Pulse is also a cause, so the cause may have ended before LinkError
  local function void follow(linkerror_cause_e cause, bit is_up);
    logic [3:0] status = rdi_vif.monitor_cb.pins.pl_state_sts;
    bit is_new = is_up && !(was_up.exists(cause) && was_up[cause]);
    was_up[cause] = is_up;
    if (is_owed.exists(cause)) begin
      all_clocks[cause]++;
      if (!is_block_waiting(status)) own_clocks[cause]++;
      if (status == StatusLinkError) judge(cause, 1, status);
      else if (own_clocks[cause] > OWN_CLOCKS || all_clocks[cause] > ALL_CLOCKS)
        judge(cause, 0, status);
    end else if (is_new && status != StatusLinkError) begin
      is_owed[cause] = 1;
      own_clocks[cause] = 0;
      all_clocks[cause] = 0;
      state_before[cause] = status;
    end
  endfunction

  // "pl_trdy must only be asserted if pl_state_sts is Active" and `pl_error` is
  // only valid there, so both gates of the mainband close before RDI leaves
  // Active. The block has requested that and doesn't control the response time.
  // The clock handshake is no reason to wait, as it runs "independent of
  // current RDI state"
  local function bit is_block_waiting(logic [3:0] status);
    return status inside {StatusActive, StatusActivePmnak} &&
           phy_control_vif.receiver_hold === 1 &&
           (phy_control_vif.ready_gate !== phy_control_vif.ready_echo ||
            phy_control_vif.ready_gate === 0 && phy_control_vif.receiver_shut === 0);
  endfunction

  protected virtual function void judge(linkerror_cause_e cause,
                                        bit is_followed, logic [3:0] status);
    if (is_followed)
      orders.sample(cause, state_before[cause], !was_up[cause],
                    all_clocks[cause] > own_clocks[cause]);
    if (all_clocks[cause] > own_clocks[cause])
      situation_log::note("link_error_waited_for_gate");
    if (is_followed && !was_up[cause])
      situation_log::note("link_error_after_pulse");
    `AGENT_CHECK_RULE(cause, is_followed,
                ("expected LinkError within %0d clocks of its own, actual %s",
                 OWN_CLOCKS, status_name(status)))
    is_owed.delete(cause);
  endfunction
endclass
