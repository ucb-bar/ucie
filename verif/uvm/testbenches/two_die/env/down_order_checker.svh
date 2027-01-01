// Checks the state of the two interfaces of a die after the end of a link:
// - FDI doesn't leave LinkError before RDI has left it
// - FDI shows a LinkReset or Disabled that RDI enters, even if RDI enters it
//   while FDI is held in LinkError
// - PHY trains only for a trigger that arrived after RDI returned to Reset
// - Training that the Adapter requested doesn't fail without a report to the
//   Adapter, whichever die started it
class down_order_checker extends uvm_component;
  localparam realtime CYCLE      = 1250ps;

  // Pattern can end this long before the PHY has detected it
  localparam realtime IN_FLIGHT  = 500ns;

  // Code for no state request
  localparam logic [3:0] NOP = '0;

  // Maximum time from the last failure of a training to LinkError on RDI
  localparam realtime TELL_LIMIT = 2us;

  ucie_env_cfg       cfg;
  virtual phy_log_if phy_log_vif;
  virtual fdi_if     fdi_vif;
  virtual link_if    remote_link_vif;
  int                die;

  local logic [3:0]    old_rdi, old_fdi, old_request;
  local logic [4:0] old_state;
  local realtime    far_edge;

  // RDI is in LinkReset or Disabled, and FDI has shown this
  local bit            is_down, shown;

  // RDI is back in Reset without a training since, a trigger for a training has
  // arrived, and a NOP has been seen that allows a new request of the Adapter
  local bit            fresh, triggered, nop_seen;
  local realtime       fresh_since;

  // Adapter sent a request during a training, and the time at which this
  // training failed
  local bit      asked;
  local realtime failed_at;

  local int unsigned   errors_left, downs_shown, late_shown, wakes;
  local int unsigned   asks, told;

  `uvm_component_utils(down_order_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    fork
      forever @(posedge remote_link_vif.tx_sb_clk) far_edge = $realtime;
      forever @(negedge phy_log_vif.clock)
        if (phy_log_vif.reset !== 1'b0) start_over();
        else begin
          judge_error();
          judge_down();
          judge_trigger();
          judge_failure();
          old_rdi     = phy_log_vif.rdi_state;
          old_fdi     = fdi_vif.state_sts;
          old_request = phy_log_vif.rdi_request;
          old_state   = phy_log_vif.ltsm_state;
        end
    join
  endtask

  local function void start_over();
    old_rdi     = FdiStateReset;
    old_fdi     = FdiStateReset;
    old_request = NOP;
    old_state   = 5'(LtsmStateReset);
    is_down     = 0;
    fresh       = 0;
    asked       = 0;
    failed_at   = 0;
  endfunction

  // FDI can't react to an error in the clock in which it leaves LinkError
  local function void judge_error();
    if (old_fdi !== FdiStateLinkError || fdi_vif.state_sts === FdiStateLinkError) return;
    errors_left++;
    if (old_rdi === FdiStateLinkError && phy_log_vif.rdi_state === FdiStateLinkError)
      `uvm_error("error_left_early", $sformatf(
        "expected FDI in LinkError as long as RDI is, it went to state 0x%0h",
        fdi_vif.state_sts))
  endfunction

  // Disabled has priority over LinkReset, so FDI stays in Disabled
  local function void judge_down();
    if (phy_log_vif.rdi_state !== old_rdi) begin
      if (is_down && !shown && phy_log_vif.rdi_state !== FdiStateLinkError &&
          !(phy_log_vif.rdi_state inside {FdiStateLinkReset, FdiStateDisabled}))
        `uvm_error("down_not_shown", $sformatf(
          "expected FDI to show state 0x%0h before RDI leaves it, FDI is in 0x%0h",
          old_rdi, fdi_vif.state_sts))
      is_down = phy_log_vif.rdi_state inside {FdiStateLinkReset, FdiStateDisabled};
      shown   = 0;
    end
    if (is_down && !shown &&
        fdi_vif.state_sts inside {phy_log_vif.rdi_state, FdiStateDisabled}) begin
      shown = 1;
      downs_shown++;
      if (phy_log_vif.rdi_state === old_rdi) late_shown++;
    end
  endfunction

  local function void judge_trigger();
    if (phy_log_vif.rdi_state === FdiStateReset && old_rdi inside
        {FdiStateLinkError, FdiStateLinkReset, FdiStateDisabled}) begin
      fresh       = 1;
      triggered   = 0;
      nop_seen    = 0;
      fresh_since = $realtime;
    end
    if (phy_log_vif.rdi_state !== FdiStateReset) fresh = 0;
    if (!fresh) return;

    // Request that took RDI out of the down state arrived before Reset, so
    // it is no trigger for a training, however long it is held. A new trigger
    // needs a NOP ahead of it while RDI is back in Reset.
    nop_seen  |= phy_log_vif.rdi_request === NOP;
    triggered |= phy_log_vif.sw_start === 1'b1 ||
                 nop_seen && phy_log_vif.rdi_request === FdiStateActive ||
                 far_edge > fresh_since - IN_FLIGHT;
    if (old_state !== 5'(LtsmStateReset) || phy_log_vif.ltsm_state !== 5'(LtsmStateSbinit))
      return;
    fresh = 0;
    wakes++;
    if (!triggered)
      `uvm_error("no_training_without_new_trigger", $sformatf(
        {"expected no training without a request, a start or a pattern since ",
         "RDI is back in Reset, it began %0.2f us after that"},
        ($realtime - fresh_since) / 1us))
  endfunction

  local function bit asks_now();
    return phy_log_vif.rdi_request === FdiStateActive && old_request === NOP;
  endfunction

  // If retries are left, the PHY trains again before it reports a failure
  local function void judge_failure();
    if (phy_log_vif.rdi_state !== FdiStateReset || phy_log_vif.rdi_request !== FdiStateActive)
    begin
      if (failed_at > 0 && phy_log_vif.rdi_state === FdiStateLinkError) told++;
      asked     = 0;
      failed_at = 0;
      return;
    end
    if (asks_now() && !(phy_log_vif.ltsm_state inside
        {5'(LtsmStateReset), 5'(LtsmStateTrainError)})) begin
      asked = 1;
      asks++;
    end
    if (!asked || phy_log_vif.more_tries !== '0) return;
    if (phy_log_vif.ltsm_state === 5'(LtsmStateTrainError) &&
        old_state !== 5'(LtsmStateTrainError)) failed_at = $realtime;
    if (failed_at > 0 && $realtime - failed_at > TELL_LIMIT) begin
      `uvm_error("failure_not_told", $sformatf(
        {"expected LinkError on RDI within %0.1f us of a failed training that ",
         "the Adapter had requested, RDI is in Reset"}, TELL_LIMIT / 1us))
      asked     = 0;
      failed_at = 0;
    end
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("down_order", $sformatf(
      {"FDI left LinkError %0d times and showed %0d down states of RDI, %0d ",
       "of them late, the PHY woke up %0d times after a down state, the ",
       "Adapter requested Active in %0d trainings and was notified of %0d ",
       "failures"}, errors_left, downs_shown, late_shown, wakes, asks, told),
      UVM_LOW)
  endfunction
endclass
