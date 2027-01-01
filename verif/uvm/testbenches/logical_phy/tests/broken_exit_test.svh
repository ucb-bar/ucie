// Local Adapter with separate delays for lp_stallack and lp_clk_ack, for
// which the spec defines no limit, while all other responses occur as usual.
// The Adapter can also be slow to stop its data. "While pl_stallreq is
// asserted, any data presented on the interface must be accepted by the
// physical layer until the rising edge of lp_stallack", so the Adapter offers a
// few more words, in LinkError too
class slow_stall_driver extends layer_upper_driver #(virtual rdi_if);
  random_delay stall_delay;
  random_delay clock_delay;

  // Number of words that the Adapter still offers during the next stall
  int unsigned words_after_stall;
  local int unsigned words_left;

  // Without data to send the Adapter still delays its stop
  localparam int unsigned IDLE_CLOCKS_MOST = 20;
  local int unsigned idle_clocks;

  `uvm_component_utils(slow_stall_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    stall_delay = random_delay::type_id::create("stall_delay");
    stall_answer.answer_delay = stall_delay;
    clock_delay = random_delay::type_id::create("clock_delay");
    clock_answer.answer_delay = clock_delay;
    answer_as_usual();
  endfunction

  // Driver itself asserts the acknowledgment only once its last request is
  // complete, and an error can occur at any time. Active until RDI shows the
  // error
  bit breaks_link;

  protected virtual function void step_engines();
    super.step_engines();
    if (!breaks_link) return;
    next.lp_linkerror = now.pl_state_sts !== StatusLinkError;
    breaks_link = next.lp_linkerror;
  endfunction

  // Event that is hidden from the driver here is not yet visible to it. A
  // Flit that the driver has started is completed
  protected virtual function void step_data_engines();
    logic stall_seen = now.pl_stallreq;
    logic [3:0] status_seen = now.pl_state_sts;
    bit is_offering = now.lp_valid && now.lp_irdy;
    if (stall_seen !== 1) begin
      words_left = words_after_stall;
      idle_clocks = 0;
    end else if (words_after_stall > 0 && !now.lp_stallack) begin
      if (is_offering && now.pl_trdy === 1 && words_left > 0) words_left--;
      idle_clocks = is_offering ? 0 : idle_clocks + 1;
      if (idle_clocks > IDLE_CLOCKS_MOST) words_left = 0;
      if (words_left > 0) now.pl_stallreq = 0;
      if (status_seen === StatusLinkError) now.pl_state_sts = StatusActive;
    end
    super.step_data_engines();
    now.pl_stallreq = stall_seen;
    now.pl_state_sts = status_seen;
  endfunction

  function void answer_as_usual();
    words_after_stall = 0;
    stall_delay.set_range(cfg.acknowledge_delay.minimum,
                          cfg.acknowledge_delay.maximum);
    clock_delay.set_range(cfg.acknowledge_delay.minimum,
                          cfg.acknowledge_delay.maximum);
  endfunction
endclass

// Either Adapter requests an exit from Active, and the link breaks before the
// exit is complete. The local Adapter may still assert lp_stallack when the
// link has been down for a long time. No state of the old exit may affect the
// next link
class broken_exit_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 10;
  localparam int unsigned PAUSE_NS_MOST = 600;

  // Link breaks this long after the stall request or the remote's request,
  // which covers both handshakes. In the design the two handshakes are only a
  // few cycles apart
  localparam int unsigned CLOCKS_MOST = 400;
  localparam int unsigned FEW_CLOCKS = 40;

  // Longer than LinkError and the next RESET in this run, in cycles of the data
  // clock, which has half the rate
  localparam int unsigned HOLD_CLOCKS_MOST = 2 * SHORT_TIMEOUT;

  // Time in a training for the response to a request of the design
  localparam int unsigned TRAINING_NS_MOST = 5000;

  // Handshake that the local Adapter delays, if any
  typedef enum int {
      AdapterDelayNone, AdapterDelayStallAck, AdapterDelayStallAckRelease, AdapterDelayClkAck,
          AdapterDelayDataStop} adapter_delay_e;

  // Fraction of the 8 ms in this run. A state that has completed everything
  // and still lasts this long waits for a response of the old link
  localparam int unsigned CLOCKS_TO_LEAVE = SHORT_TIMEOUT / 4;

  localparam int unsigned WORDS_AFTER_STALL_MOST = 8;

  // LinkError occurs before, with or after the acceptance of a word. LinkError
  // needs about as long as the stall, so this time starts at the request
  localparam int unsigned CLOCKS_TO_LINKERROR_MOST = 40;

  // While one thread waits for its last word to be accepted, another one has
  // the next word ready
  localparam int unsigned SENDERS = 2;
  local int unsigned senders_busy;
  local bit is_training_interrupted;

  typedef enum int {InterruptedExitRetrain, InterruptedExitLinkReset,
      InterruptedExitDisabled} interrupted_exit_e;
  typedef enum int {ExitBreakLocalLinkError, ExitBreakRemoteLinkError,
      ExitBreakRemoteTrainError} exit_break_e;
  typedef enum int {StallPhasePending, StallPhaseAcknowledged, StallPhaseReleasing,
      StallPhaseDone} stall_phase_e;

  local virtual rdi_if rdi_vif;
  local slow_stall_driver driver;
  local exit_watch watch;

  `uvm_component_utils(broken_exit_test)

  covergroup breaks with function sample(
      interrupted_exit_e way, bit is_local_exit, exit_break_e cause, stall_phase_e stall,
          adapter_delay_e hold);
    option.per_instance = 1;
    option.comment = "RDI-LE-03, a link that breaks during an exit from Active";
    asked: coverpoint way;
    by_us: coverpoint is_local_exit;
    broken_by: coverpoint cause;
    in_stall: coverpoint stall;
    held: coverpoint hold;
    ways: cross asked, by_us, broken_by;
    moments: cross broken_by, in_stall;
    held_exits: cross asked, by_us, held;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    breaks = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        slow_stall_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    fork
      watch_leaving();
    join_none
    repeat (EPISODES) begin
      fork
        send_both_ways();
        break_exit();
      join
      wait (senders_busy == 0);
      wait_for_arrival();
    end
  endtask

  local task break_exit();
    interrupted_exit_e way;
    exit_break_e cause;
    bit is_local_exit = $urandom_range(1);
    adapter_delay_e hold;
    if (!std::randomize(way, cause, hold) with {
      hold dist {AdapterDelayDataStop := 2, [AdapterDelayNone:AdapterDelayClkAck] := 1};
    })
      `uvm_fatal("randomize_failed", "no legal value of way, cause, hold")
    #($urandom_range(PAUSE_NS_MOST) * 1ns);
    `uvm_info("local_request_sent", $sformatf("%s by %s", way.name(),
                                 is_local_exit ? "us" : "the remote"), UVM_LOW)
    watch.start_over();
    is_training_interrupted = 0;
    if (hold == AdapterDelayStallAck)
      driver.stall_delay.set_range(0, $urandom_range(HOLD_CLOCKS_MOST));
    if (hold == AdapterDelayDataStop) begin
      driver.words_after_stall = $urandom_range(WORDS_AFTER_STALL_MOST, 1);
      cause = ExitBreakLocalLinkError;

      // Words that remain after LinkError are sent on the next link
      repeat (SENDERS)
        fork
          keep_sending();
        join_none
    end
    if (hold == AdapterDelayClkAck)
      driver.clock_delay.set_range(0, 2 * HOLD_CLOCKS_MOST);
    fork
      begin
        fork
          start_exit_request(way, is_local_exit);
          if (hold == AdapterDelayDataStop)
            break_link_in_stall(is_local_exit ? SidebandMsgUndefined :
                                              request_for(way));
          else break_link(cause,
                          is_local_exit ? SidebandMsgUndefined : request_for(way));
          begin
            wait (is_link_down(rdi_vif.pl_state_sts));
            is_training_interrupted = 1;
            note_break(way, is_local_exit, cause, hold);
          end
          if (hold == AdapterDelayStallAckRelease) begin
            wait (rdi_vif.lp_stallack === 1 || is_link_down(rdi_vif.pl_state_sts));
            driver.stall_delay.set_range(0, HOLD_CLOCKS_MOST);
          end
        join
      end
    join
    wait (env.remote.status.state == StateReset);
    env.scoreboard.to_remote.forget();
    env.scoreboard.from_remote.forget();
    if ($urandom_range(1)) break_training();

    // Stall that is still pending keeps the randomized duration
    wait (rdi_vif.pl_stallreq === 0);
    repeat (2) @(rdi_vif.monitor_transmit_cb);
    driver.answer_as_usual();
    bring_up_link();
  endtask

  // Link goes down a second time, from Reset, with the design's own request
  // for Disabled pending. The spec only recommends sending the request after
  // the training
  local task break_training();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    rdi_state_sequence disabled =
        rdi_state_sequence::type_id::create("disabled");
    rdi_state_sequence nothing = rdi_state_sequence::type_id::create("nothing");
    bit is_answered;
    active.goal = RequestActive;
    disabled.goal = RequestDisabled;
    nothing.goal = RequestNop;
    nothing.takes_back = 1;
    fork
      active.start(env.adapter.sequencer);
    join_none
    wait (rdi_vif.pl_state_sts === StatusReset && rdi_vif.pl_phyinrecenter === 1 &&
          env.remote.status.state > StateSbInit);
    `uvm_info("second_message", $sformatf("training with stall 0b%b%b", rdi_vif.pl_stallreq,
                                  rdi_vif.lp_stallack), UVM_LOW)
    watch.start_over();
    fork
      disabled.start(env.adapter.sequencer);
    join_none
    fork
      begin
        fork
          while (!watch.was_asked(SidebandMsgLinkMgmtRdiRspDisable))
            @(rdi_vif.monitor_cb);
          wait (rdi_vif.pl_state_sts !== StatusReset);
          #(TRAINING_NS_MOST * 1ns);
        join_any
        disable fork;
      end
    join
    is_answered = watch.was_asked(SidebandMsgLinkMgmtRdiRspDisable);
    repeat ($urandom_range(FEW_CLOCKS)) @(rdi_vif.monitor_cb);
    `uvm_info("second_message", $sformatf(
        "request sent 0b%b, response 0b%b, in %s, stall 0b%b%b",
        watch.has_answered(SidebandMsgLinkMgmtRdiReqDisable), is_answered,
        status_name(rdi_vif.pl_state_sts), rdi_vif.pl_stallreq, rdi_vif.lp_stallack),
        UVM_LOW)
    if (env.remote.status.state > StateSbInit && env.remote.status.state != StateActive)
      -> env.remote.messages.spoiler.abandons_training;
    if (rdi_vif.pl_state_sts === StatusReset && $urandom_range(1))
      nothing.start(env.adapter.sequencer);
    wait (env.remote.status.state == StateReset);
  endtask

  // State without data is left once the local Adapter requests Active, the
  // stall is complete and LinkError has lasted its minimum time. The same
  // applies to LinkReset with a request for Disabled. In LinkError "Physical
  // Layer must wait for lp_clk_ack before performing another state transition",
  // and no new handshake starts before the old lp_clk_ack is deasserted, so the
  // time for both is excluded there
  local task watch_leaving();
    logic [3:0] status;
    int unsigned clocks_in_state;
    int unsigned clocks_ready;
    forever begin
      layer_pins_s pins;
      @(rdi_vif.monitor_cb);
      pins = rdi_vif.monitor_cb.pins;
      if (pins.pl_state_sts !== status) begin
        status = pins.pl_state_sts;
        clocks_in_state = 0;
        clocks_ready = 0;
      end
      clocks_in_state++;
      if (!(status inside {StatusLinkReset, StatusDisabled,
                           StatusLinkError}) ||
          !(pins.lp_state_req === RequestActive ||
            pins.lp_state_req === RequestDisabled &&
            status == StatusLinkReset) || pins.lp_linkerror !== 0 ||
          pins.pl_stallreq !== 0 || pins.lp_stallack !== 0 ||
          status == StatusLinkError &&
          (pins.pl_clk_req !== pins.lp_clk_ack ||
           clocks_in_state <= cfg.linkerror_minimum())) clocks_ready = 0;
      else if (++clocks_ready == CLOCKS_TO_LEAVE)
        `uvm_error("state_is_exited", $sformatf(
            "expected %s to end within %0d clocks, actual still there",
            status_name(status), CLOCKS_TO_LEAVE))
    end
  endtask

  local task start_exit_request(interrupted_exit_e way, bit is_local_exit);
    rdi_state_sequence change;
    if (!is_local_exit) begin
      env.remote.request_state(request_for(way));
      return;
    end
    change = rdi_state_sequence::type_id::create("change");
    change.goal = way == InterruptedExitRetrain ? RequestRetrain :
                  way == InterruptedExitLinkReset ? RequestLinkReset : RequestDisabled;
    change.start(env.adapter.sequencer);
    if (change.final_status != StatusLinkReset || $urandom_range(1)) return;

    // RDI may continue to Disabled while the stall of the first transition is
    // still pending
    change = rdi_state_sequence::type_id::create("change");
    change.goal = RequestDisabled;
    change.start(env.adapter.sequencer);
  endtask

  local function sideband_msg_e request_for(interrupted_exit_e way);
    return way == InterruptedExitRetrain ? SidebandMsgLinkMgmtRdiReqRetrain :
           way == InterruptedExitLinkReset ? SidebandMsgLinkMgmtRdiReqLinkReset :
                                 SidebandMsgLinkMgmtRdiReqDisable;
  endfunction

  local task break_link_in_stall(sideband_msg_e request);
    if (request == SidebandMsgUndefined)
      wait (rdi_vif.lp_state_req !== RequestActive);
    else while (!watch.was_asked(request)) @(rdi_vif.monitor_cb);
    repeat ($urandom_range(CLOCKS_TO_LINKERROR_MOST)) @(rdi_vif.monitor_cb);
    driver.breaks_link = 1;
  endtask

  // Offers one more word at any time until the stall request arrives
  local task keep_sending();
    senders_busy++;
    while (!is_training_interrupted) begin
      rdi_data_sequence burst = rdi_data_sequence::type_id::create("burst");
      if (!burst.randomize()) `uvm_fatal("randomize_failed", "burst")
      burst.start(env.adapter.sequencer);
    end
    senders_busy--;
  endtask

  // With a request of the remote the link may also break before the design has
  // started its stall
  local task break_link(exit_break_e cause, sideband_msg_e request);
    if (request == SidebandMsgUndefined) wait (rdi_vif.pl_stallreq === 1);
    else while (!watch.was_asked(request)) @(rdi_vif.monitor_cb);
    repeat ($urandom_range($urandom_range(1) ? FEW_CLOCKS : CLOCKS_MOST))
      @(rdi_vif.monitor_cb);
    case (cause)
      ExitBreakLocalLinkError:  take_link_down();
      ExitBreakRemoteLinkError: env.remote.request_state(SidebandMsgLinkMgmtRdiReqLinkError);
      default:                  -> env.remote.messages.spoiler.abandons_training;
    endcase
  endtask

  local function void note_break(interrupted_exit_e way, bit is_local_exit, exit_break_e cause,
                                 adapter_delay_e hold);
    stall_phase_e stall;
    case ({rdi_vif.pl_stallreq === 1, rdi_vif.lp_stallack === 1})
      2'b10:   stall = StallPhasePending;
      2'b11:   stall = StallPhaseAcknowledged;
      2'b01:   stall = StallPhaseReleasing;
      default: stall = StallPhaseDone;
    endcase
    `uvm_info("training_interruption", $sformatf("%s by %s, %s, %s in %s, %s",
        way.name(), is_local_exit ? "us" : "the remote", cause.name(),
        stall.name(), status_name(rdi_vif.pl_state_sts), hold.name()), UVM_LOW)
    breaks.sample(way, is_local_exit, cause, stall, hold);
  endfunction
endclass
