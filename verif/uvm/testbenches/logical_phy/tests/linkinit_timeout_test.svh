// LINKINIT times out because the two Adapters don't reach Active. The remote
// withholds its response to the design's request, its own request, or both. The
// design's request then times out as well, and RDI enters LinkError even if
// software allows another retry.
//
// RDI may stay in Reset in two more cases. Either the design's request has time
// left when the training fails, or the local Adapter never requested Active.
//
// In the last cases the remote times out together with the design and may be
// the first to request TRAINERROR. The design stays there until its residency
// ends, and its request can time out in that time. RDI may then enter
// LinkError, or the design retries
class linkinit_timeout_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned SHORTER_STATE = SHORT_TIMEOUT / 10 * 9;
  localparam int unsigned PATIENCE = 4;
  localparam int unsigned RETRIES_LEAST = 2;
  localparam int unsigned RETRIES_MOST = 3;
  localparam int unsigned CLOSE_ENDS = 6;
  localparam int unsigned LATE_NS_MOST = 100;

  typedef enum int {LinkInitRemoteSilent, LinkInitRemoteOnlyResponds, LinkInitRemoteOnlyRequests,
                LinkInitReqWithinTime, LinkInitNoRequest} linkinit_case_e;

  `uvm_component_utils(linkinit_timeout_test)

  covergroup timeouts with function sample(linkinit_case_e way, bit has_retries,
                                           bit has_start, bit is_close);
    option.per_instance = 1;
    option.comment = "LINKINIT that runs out";
    who_is_missing: coverpoint way;
    retries: coverpoint has_retries;
    start_after_it: coverpoint has_start;
    both: cross who_is_missing, retries;
    both_run_out: coverpoint way iff (is_close) {
      bins ways[] = {LinkInitRemoteSilent, LinkInitRemoteOnlyResponds, LinkInitRemoteOnlyRequests};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    timeouts = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.remote.starts_training = 0;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.training_retries.judges_silence = 1;
    super.run_stimulus();
    for (linkinit_case_e way = way.first(); ; way = way.next()) begin
      run_out(way, 0);
      run_out(way, $urandom_range(RETRIES_MOST, RETRIES_LEAST));
      if (way == way.last()) break;
    end
    repeat (CLOSE_ENDS)
      run_out(linkinit_case_e'($urandom_range(32'(LinkInitRemoteOnlyRequests))),
              $urandom_range(RETRIES_MOST, RETRIES_LEAST), 1);
  endtask

  local task run_out(linkinit_case_e way, int unsigned amount, bit is_close = 0);

    // Without a request RDI would stay in LinkError, which prevents the Start
    bit has_start = way != LinkInitNoRequest && $urandom_range(1);
    write_timers(way == LinkInitReqWithinTime ? SHORTER_STATE : SHORT_TIMEOUT,
                 SHORT_TIMEOUT, control_vif.reset_minimum,
                 control_vif.linkerror_minimum);

    // Otherwise the design times out first
    env.remote.set_time_limits(
        (is_close ? 1 : PATIENCE) * SHORT_TIMEOUT *
            logical_phy_config::CLOCK_PERIOD,
        env.remote.residency_minimum);
    end_link();
    leave_to_reset();
    wait (control_vif.link_state === LINK_IN_RESET);
    control_vif.retry_amount = amount;
    `uvm_info("link_error_episode", $sformatf("%s, %0d retries%s%s", way.name(), amount,
        is_close ? ", the remote runs out too" : "",
        has_start ? ", a Start after it" : ""), UVM_LOW)
    timeouts.sample(way, amount > 0, has_start, is_close);
    env.remote.rdi.holds_answers = way inside {LinkInitRemoteSilent, LinkInitRemoteOnlyRequests};
    env.remote.rdi.holds_active_request = way inside {
        LinkInitRemoteSilent, LinkInitRemoteOnlyResponds, LinkInitReqWithinTime};
    start_training();
    wait (control_vif.link_state === LINK_IN_SBINIT);
    fork
      if (way != LinkInitNoRequest) begin
        if (is_close) begin
          wait (control_vif.link_state === LINK_IN_LINKINIT);
          #($urandom_range(LATE_NS_MOST) * 1ns);
        end
        bring_up_link();
      end
      begin
        await_failure(way, is_close);
        env.remote.rdi.holds_answers = 0;
        env.remote.rdi.holds_active_request = 0;
        if (has_start) begin
          wait (rdi_vif.pl_state_sts === StatusReset);
          start_training();
        end
      end
    join
    if (way == LinkInitNoRequest) bring_up_link();
    exchange_data();
  endtask

  local task await_failure(linkinit_case_e way, bit is_close);
    realtime limit = control_vif.state_timeout * logical_phy_config::CLOCK_PERIOD;
    realtime since;
    wait (control_vif.link_state === LINK_IN_LINKINIT);
    since = $realtime;
    fork
      begin
        fork
          wait (control_vif.link_state !== LINK_IN_LINKINIT);
          #(limit * 3 / 2);
        join_any
        disable fork;
      end
    join
    if (control_vif.link_state !== LINK_IN_TRAINERROR)
      `uvm_error("linkinit_ends", $sformatf(
          "expected TRAINERROR within %0t, actual state %0d after %0t",
          limit * 3 / 2, control_vif.link_state, $realtime - since))
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError);
          wait (control_vif.link_state === LINK_IN_SBINIT);
          #(limit / 2);
        join_any
        disable fork;
      end
    join
    if (!is_close &&
        way inside {LinkInitRemoteSilent, LinkInitRemoteOnlyResponds, LinkInitRemoteOnlyRequests} &&
        rdi_vif.pl_state_sts !== StatusLinkError)
      `uvm_error("req_timeout_reported", $sformatf(
          "expected LinkError when the design's request for Active timed out, actual %0h",
          rdi_vif.pl_state_sts))
  endtask
endclass
