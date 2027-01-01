// Models the Lower Layer, which is the PHY on RDI and the Adapter on FDI. The
// model includes the layers below it, such as link training and the requests of
// the remote.
class layer_lower_driver #(type vif_t = int) extends layer_driver #(vif_t);
  `uvm_component_param_utils(layer_lower_driver #(vif_t))

  // Steps of a change of state
  typedef enum int {
    ChangePhaseSettled,

    // Upper Layer has to finish its Flit first
    ChangePhaseWaitingStall,

    // No more data arrives, so the state may change
    ChangePhaseStalled,

    // State has changed, and the stall handshake ends after it
    ChangePhaseReleasing,

    // Stall handshake ends before the state changes
    ChangePhaseReleasedEarly,

    // Stall handshake ends without a change of state, and data continues
    ChangePhaseResuming
  } change_phase_e;

  typedef enum int {LinkPhaseIdle, LinkPhaseTraining, LinkPhasePresent} link_phase_e;

  protected change_phase_e change;

  local layer_speed_pins speed_pins;

  // Next state of the link. The current state means that no change is
  // planned.
  protected logic [3:0] target;
  local int unsigned change_wait_clocks;

  // Drawn once for each stall. If drawn in every clock, a change that has to
  // wait for the receiver to close would almost never happen.
  local bit cancels_transition;

  local bit wait_is_chosen;

  // Stall without a change of state
  local layer_seq_item stall_only_item;

  // How pl_trdy returns after a stall without a change of state. The pin may
  // stay asserted, or wait for lp_irdy.
  local bit keeps_ready_after_stall;
  local bit waits_for_irdy_after_stall;

  // Wait ends when the test clears the setting that caused it
  local bit waits_by_setting;

  // pl_trdy is asserted for a single data clock, and then not before the Upper
  // Layer offers a word
  local bit shows_ready_once;
  int unsigned lone_ready_clocks;

  // That single clock may be over while lp_stallack is still asserted
  local bit shows_ready_early;
  local bit ready_once_done;
  local int unsigned early_ready_wait;
  int unsigned early_ready_clocks;

  // Number of data clocks for which pl_trdy stays asserted after the rise
  // of lp_stallack
  local int unsigned ready_clocks_left;

  // LinkError waits for pl_trdy to fall
  local bit closing_ready;

  protected link_phase_e link;
  local int unsigned training_wait;
  local bit shows_level_first;
  local bit trainerror_may_end;
  local int unsigned trainerror_wait;

  // Clock was gated while pl_phyinrecenter was asserted, and was confirmed
  // after that. An acknowledge from before the training doesn't count.
  local bit training_while_clock_gated;
  local bit training_clock_confirmed;
  protected int unsigned recenter_wait;

  protected bit nop_seen;
  protected bit active_after_nop;
  protected bit went_down;

  // LayerErrorRecenterLosesClock lasts longer than one clock
  local bit false_training_active;

  // LayerErrorRecenterTooShort delays the clock request by more than the fall
  // of the acknowledge takes plus the time that the checker allows
  localparam int unsigned SHORT_RECENTER_CLOCKS = 200;

  local bit ends_itself;
  protected bit trains_early;

  // For the fault that keeps pl_inband_pres asserted
  local bit presence_is_stuck;
  local bit trainerror_is_false;
  local int unsigned clocks_refused;

  // Request in Reset that is accepted even if it changes afterwards, or NOP
  local logic [3:0] request_before;
  local logic [3:0] kept_request;

  // Training ends before a request for LinkReset or Disabled is accepted
  local bit finishes_training;
  local int unsigned linkerror_clocks;

  // Pulse on lp_linkerror is enough, so the request is stored
  local bit linkerror_request_seen;

  // Change of state caused by the link instead of a request
  local layer_seq_item command;
  local layer_seq_item error_report;

  // Remaining clocks of the last error pulse
  local int unsigned pulse_clocks_remaining;
  protected bit error_pending;

  // Link will be lost before it reaches Active. The clocks count from now
  // or from the request for Active.
  local bit link_loss_planned;
  local bit link_loss_awaits_request;

  // Delay in clocks from a link lost in Retrain to the change of state
  local int unsigned lost_retrain_wait;
  local bit drops_in_lost_retrain;
  local int unsigned delivered_in_lost_retrain;
  local int unsigned dropped_in_lost_retrain;
  local int unsigned link_loss_clocks;

  // Delay in clocks from LinkError to a stall in that state
  local int unsigned error_stall_wait;

  // Clocks until a late link becomes visible
  local int unsigned late_presence_wait;

  local realtime link_down_start_time;

  // Remaining length of pl_error in data clocks
  local int unsigned error_clocks_remaining;
  local bit error_until_state_exit;
  local bit error_end_required;

  // For a LinkError that the PHY enters without a request from a state with a
  // gated clock. The PHY may request the clock before the change of state, or
  // change the state first and then ensure that the change was sampled.
  local bit clock_handshake_pending;
  local bit requests_clock_first;

  localparam int unsigned DOOM_MOST = 60;
  localparam int unsigned ERROR_STALL_MOST = 30;
  localparam int unsigned DOOM_AFTER_REQUEST_MOST = 8;

  // "The level then rises there, within the first three clocks", and the clock
  // in which the state changes is the first of them
  localparam int unsigned LATE_PRESENCE_MOST = 2;
  localparam int unsigned EARLY_READY_WAIT_MOST = 2;

  // Refusal of a PM request takes one to two microseconds, the time for
  // which the remote observes its own side
  localparam int unsigned PM_MICROSECONDS_LEAST = 1;
  localparam int unsigned PM_MICROSECONDS_MOST = 2;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    speed_pins = layer_speed_pins::type_id::create("speed_pins");
  endfunction

  protected virtual task wait_clock();
    @(layer_vif.lower_cb);
  endtask

  protected virtual function bit in_reset();
    return layer_vif.lower_cb.reset !== 0;
  endfunction

  protected virtual function void sample_pins();
    layer_pins_s pins = layer_vif.lower_cb.pins;
    now = next;
    now.lp_irdy = pins.lp_irdy;
    now.lp_valid = pins.lp_valid;
    now.lp_state_req = pins.lp_state_req;
    now.lp_linkerror = pins.lp_linkerror;
    now.lp_stallack = pins.lp_stallack;
    now.lp_clk_ack = pins.lp_clk_ack;
    now.lp_wake_req = pins.lp_wake_req;
    now.lp_cfg_vld = pins.lp_cfg_vld;
    now.lp_cfg_crd = pins.lp_cfg_crd;
    now.lp_cfg = pins.lp_cfg;
  endfunction

  protected virtual task drive_data_clocks();
    fork
      forever begin
        @(layer_vif.lower_transmit_cb);
        now.lp_stallack = layer_vif.lower_transmit_cb.pins.lp_stallack;
        now.lp_irdy = layer_vif.lower_transmit_cb.pins.lp_irdy;
        if (!in_reset()) step_ready();
        layer_vif.lower_transmit_cb.pl_trdy <= next.pl_trdy;
      end
      forever begin
        @(layer_vif.lower_receive_cb);
        sample_receive_pins(layer_vif.lower_receive_cb.pins);
        if (!in_reset()) step_data();
        drive_receive_pins(next);
      end
    join
  endtask

  // State as sampled by the other side at this clock, which decides whether
  // that side accepted the data
  protected virtual function void sample_receive_pins(layer_pins_s pins);
    now.pl_valid = pins.pl_valid;
    now.pl_state_sts = pins.pl_state_sts;
  endfunction

  protected virtual function void drive_control_pins(layer_pins_s pins);
    layer_vif.lower_cb.pl_retimer_crd <= pins.pl_retimer_crd;
    layer_vif.lower_cb.pl_state_sts <= pins.pl_state_sts;
    layer_vif.lower_cb.pl_inband_pres <= pins.pl_inband_pres;
    layer_vif.lower_cb.pl_cerror <= pins.pl_cerror;
    layer_vif.lower_cb.pl_nferror <= pins.pl_nferror;
    layer_vif.lower_cb.pl_trainerror <= pins.pl_trainerror;
    layer_vif.lower_cb.pl_phyinrecenter <= pins.pl_phyinrecenter;

    // With a separate data clock, a value set here changes the pin at the next
    // edge of that clock
    stall_level.percent = cfg.breaks_stall_percent;
    layer_vif.lower_stall_cb.pl_stallreq <=
        stall_level.show(pins.pl_stallreq, now.lp_stallack === 0);
    stall_level.follow(pins.pl_stallreq, layer_vif.lower_cb.pins.pl_stallreq,
                       now.lp_stallack);
    layer_vif.lower_cb.pl_speedmode <= pins.pl_speedmode;
    layer_vif.lower_cb.pl_max_speedmode <= pins.pl_max_speedmode;
    layer_vif.lower_cb.pl_lnk_cfg <= pins.pl_lnk_cfg;
    layer_vif.lower_cb.pl_clk_req <= pins.pl_clk_req;
    layer_vif.lower_cb.pl_wake_ack <= pins.pl_wake_ack;
    layer_vif.lower_cb.pl_cfg_vld <= pins.pl_cfg_vld;
    layer_vif.lower_cb.pl_cfg_crd <= pins.pl_cfg_crd;
    layer_vif.lower_cb.pl_cfg <= pins.pl_cfg;
  endfunction

  protected virtual function void drive_data_pins(layer_pins_s pins);
    layer_vif.lower_transmit_cb.pl_trdy <= pins.pl_trdy;
    drive_receive_pins(pins);
  endfunction

  protected virtual function void drive_receive_pins(layer_pins_s pins);
    layer_vif.lower_receive_cb.pl_valid <= pins.pl_valid;
    layer_vif.lower_receive_cb.pl_data <= next_data ^ data_fault;
    layer_vif.lower_receive_cb.pl_error <= pins.pl_error;
  endfunction

  protected virtual function void restart();
    super.restart();
    if (command != null) command.finish(StatusReset, 1);
    if (error_report != null) error_report.finish(StatusReset, 1);
    end_lone_stall(1);
    waits_for_irdy_after_stall = 0;
    shows_ready_once = 0;
    closing_ready = 0;
    command = null;
    error_report = null;
    pulse_clocks_remaining = 0;
    error_pending = 0;
    change = ChangePhaseSettled;
    wait_is_chosen = 0;
    presence_is_stuck = 0;
    trainerror_is_false = 0;
    clocks_refused = 0;
    trainerror_may_end = 0;
    went_down = 0;
    trains_early = 0;
    link_loss_planned = 0;
    lost_retrain_wait = 0;
    late_presence_wait = 0;
    error_stall_wait = 0;
    clock_handshake_pending = 0;
    link = LinkPhaseIdle;
    link_down_start_time = -cfg.link_down_time;
    target = StatusReset;
    linkerror_request_seen = 0;
    forget_requests();
    next.pl_clk_req = own_clock.request;
  endfunction

  protected virtual function void accept_state_item(layer_seq_item item);
    if (!(item.operation inside {LayerOperationEnterState, LayerOperationReportError,
                                 LayerOperationStallOnly}))
      `uvm_fatal("item", {"not for the Lower Layer: ", item.convert2string()})
    if (item.operation == LayerOperationEnterState) overtake_commands(item);
    state_items.push_back(item);
  endfunction

  // Command for a lower state may replace a pending one, as the link may
  // never reach the state that the current command waits for
  local function void overtake_commands(layer_seq_item item);
    layer_seq_item waiting[$] = state_items;
    state_items.delete();
    foreach (waiting[i])
      if (gives_way(waiting[i], item)) waiting[i].finish(next.pl_state_sts, 1);
      else state_items.push_back(waiting[i]);
    if (command == null || !gives_way(command, item)) return;
    command.finish(next.pl_state_sts, 1);
    command = null;
  endfunction

  local function bit gives_way(layer_seq_item waiting, layer_seq_item item);
    return waiting.operation == LayerOperationEnterState && waiting.target != item.target &&
           waiting.target != StatusLinkError &&
           is_link_down(item.target) && item.target != StatusReset &&
           is_legal_transition(waiting.target, item.target);
  endfunction

  protected virtual function void step_engines();
    own_clock.observe(now.lp_clk_ack);
    step_clock_items();
    note_requests();
    take_state_item();
    step_training_error();
    step_error_report();
    step_link();
    step_own_pins();
    step_state();
    follow_state();
    step_speed();
    if (!cfg.has_separate_clocks) begin
      step_ready();
      step_data();
    end
    if (next.pl_inband_pres || next.pl_phyinrecenter)
      config_channel.drop_old_packets(next.pl_state_sts, next.pl_inband_pres);
    else if (cfg.drops_old_messages && is_link_down(next.pl_state_sts) ||
             drops_in_lost_retrain && next.pl_state_sts == StatusRetrain)
      config_channel.drop_messages(next.pl_state_sts);

    // No more packets arrive from the remote
    else if (cfg.loses_presence && is_active(next.pl_state_sts))
      config_channel.drop_messages(next.pl_state_sts, .drops_answers(1),
                                   .drops_requests(1));
    config_channel.withholds_credits = cfg.withholds_credits;
    config_channel.step(own_clock, now.lp_cfg_vld, now.lp_cfg, now.lp_cfg_crd,
                        next.pl_state_sts);
    count_in_lost_retrain();
    link_status.credits_owed = config_channel.credits_to_return;
    if (!cfg.withholds_wake || clock_answer.acknowledge)
      clock_answer.step(now.lp_wake_req);
    own_clock.settle();
    next.pl_cfg_vld = config_channel.valid;
    next.pl_cfg = config_channel.phase;
    next.pl_cfg_crd = config_channel.credit;
    next.pl_wake_ack = clock_answer.acknowledge;
    next.pl_clk_req = own_clock.request;
  endfunction

  // Counts both outcomes for the report
  local function void count_in_lost_retrain();
    if (next.pl_state_sts == StatusRetrain && !next.pl_inband_pres &&
        !next.pl_phyinrecenter) begin
      delivered_in_lost_retrain += config_channel.messages_begun;
      dropped_in_lost_retrain += config_channel.messages_dropped;
    end
    config_channel.messages_begun = 0;
    config_channel.messages_dropped = 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (delivered_in_lost_retrain + dropped_in_lost_retrain != 0)
      `uvm_info("lost_retrain", $sformatf(
          "%0d messages delivered after the link was lost, %0d dropped",
          delivered_in_lost_retrain, dropped_in_lost_retrain), UVM_LOW)
  endfunction

  // For pins that only one of the two interfaces has
  protected virtual function void step_own_pins();
  endfunction

  // For pins that have to change in the same clock as the state
  protected virtual function void follow_state();
  endfunction

  // Whether the Upper Layer accepts data now, and whether a new Flit may start
  protected virtual function bit is_receiver_open(layer_pins_s pins);
    return is_active(pins.pl_state_sts);
  endfunction

  protected virtual function bit takes_new_flits();
    return is_active(next.pl_state_sts) &&
           (change == ChangePhaseSettled || cfg.sends_in_stall && is_in_stall());
  endfunction

  // Stall is pending, or it was acknowledged and the state doesn't change yet
  local function bit is_in_stall();
    if (change == ChangePhaseWaitingStall) return 1;
    return change == ChangePhaseStalled &&
           (cfg.holds_stall || !wait_is_chosen || change_wait_clocks != 0);
  endfunction

  protected virtual function bit may_enter_active();
    return !next.pl_phyinrecenter;
  endfunction

  // pl_inband_pres rises in the same clock in which pl_phyinrecenter falls, as
  // both together show the Adapter that a link is being trained. Packets of the
  // previous link are sent first.
  protected virtual function bit may_show_presence();
    return (own_clock.is_granted() || shows_level_first && training_clock_confirmed) &&
           now.pl_phyinrecenter && config_channel.is_idle();
  endfunction

  // Whether pl_phyinrecenter may rise before the clock is requested. The spec
  // permits this on FDI. On RDI it only names pl_inband_pres.
  protected virtual function bit may_recenter_unasked();
    return 0;
  endfunction

  // Called before every change of state except one to LinkError. Data pins are
  // cleared by their own clock, which may be slow.
  protected virtual function bit may_leave_for(logic [3:0] status);
    if (flit != null) return 0;
    if (error_pending && next.pl_error) return error_falls_with_state();
    return !next.pl_valid && !next.pl_error;
  endfunction

  local function void forget_requests();
    nop_seen = 0;
    active_after_nop = 0;
    linkerror_clocks = 0;
    kept_request = RequestNop;
  endfunction

  local function bit can_leave_reset();
    return nop_seen && (link != LinkPhaseTraining || !finishes_training);
  endfunction

  local function void note_requests();
    if (now.lp_state_req !== request_before) begin
      if (next.pl_state_sts == StatusReset && can_leave_reset() &&
          kept_request == RequestNop &&
          now.lp_state_req inside {RequestLinkReset, RequestDisabled} &&
          happens(cfg.keeps_first_request_percent))
        kept_request = now.lp_state_req;
      request_before = now.lp_state_req;
    end
    if (now.lp_state_req === RequestNop) nop_seen = 1;
    if (now.lp_state_req === RequestActive && nop_seen) active_after_nop = 1;
    if (now.pl_state_sts == StatusLinkError) linkerror_clocks++;
    if (now.lp_linkerror === 1 && now.pl_state_sts != StatusLinkError)
      linkerror_request_seen = 1;
  endfunction

  local function void take_state_item();
    if (command != null || error_report != null || state_items.size() == 0)
      return;
    if (state_items[0].operation == LayerOperationStallOnly) begin
      if (stall_only_item != null) return;
      stall_only_item = state_items.pop_front();
      start_own_wait();
      if (next.pl_state_sts != StatusActive) end_lone_stall(1);
    end else if (state_items[0].operation == LayerOperationEnterState) begin
      // Command waits while no transition leads from the current state to
      // its target
      if (next.pl_state_sts == state_items[0].target) begin
        state_items[0].finish(next.pl_state_sts);
        void'(state_items.pop_front());
      end else if (is_legal_transition(next.pl_state_sts,
                                       state_items[0].target) &&
                   may_command(state_items[0].target)) begin
        command = state_items.pop_front();
        start_own_wait();
      end
    end else begin
      error_report = state_items.pop_front();

      // Framing error needs a running link
      if (error_report.reported_error == LayerReportedErrorFraming && !takes_new_flits())
        drop_error_report();
    end
  endfunction

  local function void step_speed();
    if (cfg.follows_speed)
      speed_pins.follow(now.pl_state_sts, next.pl_state_sts, cfg.speed);
    else speed_pins.step(now.pl_state_sts, next.pl_state_sts,
                         cfg.fastest_speed);
    next.pl_speedmode = speed_pins.shown.mode;
    next.pl_max_speedmode = speed_pins.shown.maximum;
    next.pl_lnk_cfg = speed_pins.shown.width;
  endfunction

  // PHY's own changes don't wait as long as the response to a request
  local function void start_own_wait();
    if (change == ChangePhaseSettled) wait_is_chosen = 0;
  endfunction

  local function void end_lone_stall(bit was_aborted = 0);
    if (stall_only_item != null) stall_only_item.finish(next.pl_state_sts, was_aborted);
    stall_only_item = null;
  endfunction

  // Only a link that is present retrains, and only a trained link forwards a
  // request of the remote
  local function bit may_command(logic [3:0] target);
    if (target == StatusRetrain) return is_active(next.pl_state_sts);
    if (target == StatusReset) return 1;
    if (permission.obeys_when_absent) return 1;
    return target == StatusLinkError || link == LinkPhasePresent;
  endfunction

  local function void drop_error_report();
    error_report.finish(next.pl_state_sts, 1);
    error_report = null;
  endfunction

  // pl_trainerror may stay asserted for some time in Reset after LinkError. The
  // state only continues after the clock in which the pin fell.
  local function void step_training_error();
    if (!trainerror_may_end) return;
    if (trainerror_wait > 0) trainerror_wait--;
    else if (next.pl_trainerror) next.pl_trainerror = 0;
    else trainerror_may_end = 0;
  endfunction

  // Framing error belongs to the data and is driven together with the data
  local function void step_error_report();
    bit report_was_asserted = next.pl_cerror || next.pl_nferror;
    if (pulse_clocks_remaining != 0) pulse_clocks_remaining--;
    if (pulse_clocks_remaining != 0) begin
      // "Clock gating can resume once pl_cerror de-asserts"
      own_clock.need();
      return;
    end
    next.pl_cerror = 0;
    next.pl_nferror = 0;
    if (error_report == null) return;
    case (error_report.reported_error)
      LayerReportedErrorFraming: return;
      LayerReportedErrorTraining: begin
        // New error isn't visible while the pin is still asserted for the
        // previous one
        if (trainerror_may_end) return;
        next.pl_trainerror = 1;
      end
      default: begin
        // Two errors need at least one clock between them
        if (report_was_asserted) return;
        if (permits_clock_gating(next.pl_state_sts)) begin
          own_clock.need();
          if (!own_clock.is_granted()) return;
        end
        pulse_clocks_remaining = draw_pulse();
        next.pl_cerror = error_report.reported_error != LayerReportedErrorNonfatal;
        next.pl_nferror = error_report.reported_error != LayerReportedErrorCorrectable;
      end
    endcase
    error_report.finish(next.pl_state_sts);
    error_report = null;
  endfunction

  local function int unsigned draw_pulse();
    if (cfg.error_pulse_least > 1 || $urandom_range(1))
      return $urandom_range(
          cfg.error_pulse_most > cfg.error_pulse_least ? cfg.error_pulse_most
                                                       : cfg.error_pulse_least,
          cfg.error_pulse_least);
    return 1;
  endfunction

  local function void note_link_down();
    link = LinkPhaseIdle;
    went_down = 1;
    trains_early = happens(cfg.early_training_percent);
  endfunction

  local function bit may_train_in(logic [3:0] status);
    return status == StatusReset ||
           trains_early && status inside {StatusLinkReset, StatusDisabled};
  endfunction

  // Level is visible for at least one clock before the clock request
  local function void hold_clock_back();
    int unsigned clocks = 1 + cfg.transition_delay.draw();
    if (clocks >= RECENTER_REQUEST_CLOCKS) clocks = RECENTER_REQUEST_CLOCKS - 1;
    own_clock.hold_back(clocks);
  endfunction

  // Visible part of link training
  local function void step_link();
    logic [3:0] status = next.pl_state_sts;
    if (lost_retrain_wait != 0) begin
      lost_retrain_wait--;
      if (lost_retrain_wait == 0 && status == StatusRetrain)
        linkerror_request_seen = 1;
    end
    case (link)
      LinkPhaseIdle: begin
        next.pl_phyinrecenter = 0;
        if (!may_train_in(status) || cfg.holds_start) return;

        // Link that went down waits for a new request
        if (status == StatusReset && went_down && !active_after_nop &&
            !cfg.remote_starts_training) return;
        link = LinkPhaseTraining;
        finishes_training = happens(cfg.exit_after_training_percent);
        training_wait = cfg.training_delay.draw();
        shows_level_first = happens(cfg.level_before_clock_percent);
        training_while_clock_gated = 0;
        training_clock_confirmed = 0;
      end
      LinkPhaseTraining: begin
        if (!may_train_in(status)) begin
          // Level needs the clock handshake even if it ends early
          if (next.pl_phyinrecenter) own_clock.need();
          if (late_presence_wait > 1) begin
            late_presence_wait--;
            return;
          end

          // Without the clock the level can't rise in time, and it stays low
          if (next.pl_phyinrecenter && !own_clock.is_granted()) begin
            late_presence_wait = 0;
            return;
          end
          if (late_presence_wait != 0) begin
            late_presence_wait = 0;
            link = LinkPhasePresent;
            next.pl_inband_pres = 1;
            next.pl_phyinrecenter = 0;
            return;
          end
          note_link_down();
          next.pl_phyinrecenter = 0;
          return;
        end

        // Packets of the previous link are sent before the new link becomes
        // visible
        if (config_channel.is_idle() && !next.pl_phyinrecenter &&
            shows_level_first && may_recenter_unasked()) begin
          next.pl_phyinrecenter = 1;
          hold_clock_back();
        end
        if (now.pl_phyinrecenter && now.lp_clk_ack === 0)
          training_while_clock_gated = 1;
        if (training_while_clock_gated && own_clock.is_granted())
          training_clock_confirmed = 1;
        if (!shows_level_first || !training_clock_confirmed) own_clock.need();
        if (own_clock.is_requested() && config_channel.is_idle())
          next.pl_phyinrecenter = 1;
        if (training_wait > 0) training_wait--;
        else if (status == StatusReset && cfg.fails_training) begin
          if (cfg.holds_training) return;
          own_clock.need();
          if (!now.pl_phyinrecenter || !own_clock.is_granted()) return;
          link = LinkPhaseIdle;
          next.pl_phyinrecenter = 0;
        end else if (status == StatusReset && permission.shows_presence &&
                 !cfg.holds_training && may_show_presence()) begin
          link = LinkPhasePresent;
          next.pl_inband_pres = 1;
          next.pl_phyinrecenter = 0;
          plan_link_loss(cfg.presence_lost_in_reset_percent);
          if (shows_level_first) hold_clock_back();
        end
      end
      default: begin
        if (is_link_down(status) && status != StatusReset) begin
          own_clock.need();
          if (!own_clock.is_granted()) return;
          next.pl_inband_pres = 0;
          note_link_down();
        end else if (cfg.loses_presence && is_active(status)) begin
          own_clock.need();
          if (own_clock.is_granted()) next.pl_inband_pres = 0;
        end else if (link_loss_planned &&
                     status inside {StatusReset, StatusRetrain} &&
                     is_link_loss_due()) begin
          own_clock.need();
          if (own_clock.is_granted()) lose_link(status);
        end else if (status == StatusRetrain) begin
          next.pl_phyinrecenter = recenter_wait > 0 || cfg.holds_training;
          if (recenter_wait > 0) recenter_wait--;
        end else if (status != StatusReset || own_clock.is_granted())
          next.pl_phyinrecenter = 0;
      end
    endcase

    // Upper Layer has to sample pl_inband_pres before the state changes
    if (next.pl_inband_pres && status == StatusReset) own_clock.need();
  endfunction

  local function void plan_link_loss(int unsigned percent);
    link_loss_planned = happens(percent) && !cfg.holds_training;
    link_loss_awaits_request = $urandom_range(1);
    link_loss_clocks = $urandom_range(link_loss_awaits_request ? DOOM_AFTER_REQUEST_MOST
                                                   : DOOM_MOST);
  endfunction

  local function bit is_link_loss_due();
    if (link_loss_awaits_request && now.lp_state_req !== RequestActive) return 0;
    if (link_loss_clocks == 0) return 1;
    link_loss_clocks--;
    return 0;
  endfunction

  // pl_inband_pres stays "until Physical Layer determines the Link is down".
  // From Reset the remote starts a new training. From Retrain the link enters
  // LinkError.
  local function void lose_link(logic [3:0] status);
    link_loss_planned = 0;
    next.pl_inband_pres = 0;
    note_link_down();
    if (status == StatusReset) begin
      went_down = 0;
      return;
    end
    next.pl_phyinrecenter = 0;
    if ($urandom_range(1)) next.pl_trainerror = 1;
    lost_retrain_wait = $urandom_range(cfg.lost_retrain_most, 1);
    drops_in_lost_retrain =
        cfg.drops_old_messages &&
        !happens(cfg.delivers_in_lost_retrain_percent);
  endfunction

  local function logic [3:0] choose_status();
    logic [3:0] wanted = choose_wanted();
    return permission.may_enter(wanted) ? wanted : next.pl_state_sts;
  endfunction

  local function logic [3:0] choose_wanted();
    logic [3:0] status = next.pl_state_sts;
    logic [3:0] request = now.lp_state_req;
    if (linkerror_request_seen || next.pl_trainerror && !trainerror_may_end)
      if (status != StatusLinkError) return StatusLinkError;
    if (trainerror_may_end) return status;
    if (command != null && command.target != StatusReset &&
        is_legal_transition(status, command.target))
      return passes_active() ? StatusActive : command.target;
    if (error_pending && is_active(status)) return StatusRetrain;
    case (status)
      StatusReset: begin
        if (kept_request != RequestNop) request = kept_request;
        if (can_leave_reset()) begin
          if (request === RequestLinkReset) return StatusLinkReset;
          if (request === RequestDisabled) return StatusDisabled;
        end
        if (active_after_nop && request === RequestActive &&
            link == LinkPhasePresent && !link_loss_planned && may_enter_active())
          return StatusActive;
      end
      StatusActive:
        case (request)
          RequestL1, RequestL2: return StatusActivePmnak;
          RequestRetrain:       return StatusRetrain;
          RequestLinkReset:     return StatusLinkReset;
          RequestDisabled:      return StatusDisabled;
          default:              ;
        endcase
      StatusActivePmnak: if (request === RequestActive) return StatusActive;
      StatusRetrain: begin
        if (request === RequestLinkReset) return StatusLinkReset;
        if (request === RequestDisabled) return StatusDisabled;
        if (active_after_nop && request === RequestActive &&
            recenter_wait == 0 && !link_loss_planned && !linkerror_request_seen &&
            lost_retrain_wait == 0 &&
            may_enter_active()) return StatusActive;
      end
      StatusLinkReset, StatusDisabled: begin
        if (status == StatusLinkReset && request === RequestDisabled &&
            !is_reset_commanded()) return StatusDisabled;
        if (link != LinkPhasePresent && late_presence_wait == 0 &&
            $realtime - link_down_start_time >= cfg.link_down_time &&
            (request === RequestActive || leaves_by_itself()))
          return StatusReset;
      end
      StatusLinkError:
        if ((request === RequestActive || leaves_by_itself()) &&
            now.lp_linkerror === 0 &&
            link == LinkPhaseIdle && change == ChangePhaseSettled && !clock_handshake_pending &&
            linkerror_clocks > cfg.linkerror_residency && !next.pl_trdy &&
            may_leave_for(StatusReset)) return StatusReset;
      default: ;
    endcase
    return status;
  endfunction

  // Caused by an internal reset or by software that clears the error, instead
  // of a request for Active
  local function bit leaves_by_itself();
    return ends_itself || is_reset_commanded();
  endfunction

  local function bit is_reset_commanded();
    return command != null && command.target == StatusReset;
  endfunction

  // The remote requests an exit on a link that has just been trained
  local function bit passes_active();
    return command.passes_active && next.pl_state_sts == StatusReset &&
           link == LinkPhasePresent && !link_loss_planned && may_enter_active();
  endfunction

  // With a separate data clock pl_trdy would fall after the change of state,
  // and no word may be accepted in LinkError without a stall. The stall also
  // belongs to the data clock, so it has to be visible on the pin first.
  local function bit is_ready_shut();
    if (!cfg.has_separate_clocks ||
        next.pl_stallreq && layer_vif.lower_cb.pins.pl_stallreq === 1) return 1;
    closing_ready = 1;
    return !next.pl_trdy;
  endfunction

  local function void step_state();
    target = choose_status();
    request_pending_clock();
    if (target != StatusLinkError) closing_ready = 0;

    // LinkError doesn't wait for the stall handshake
    if (target == StatusLinkError && next.pl_state_sts != target) begin
      if (!is_wait_over() || !clock_allows_linkerror()) return;
      if (!is_ready_shut()) begin
        change_wait_clocks = 0;
        wait_is_chosen = 1;
        return;
      end
      closing_ready = 0;
      move_to(target);

      // Stall may be acknowledged and ended in this same clock
      if (change inside {ChangePhaseReleasedEarly, ChangePhaseStalled, ChangePhaseResuming} ||
          change == ChangePhaseWaitingStall && !next.pl_stallreq) change = ChangePhaseReleasing;
      return;
    end
    case (change)
      ChangePhaseSettled: begin
        if (is_error_stall_due()) begin
          next.pl_stallreq = 1;
          change = ChangePhaseWaitingStall;
          return;
        end
        if (target == next.pl_state_sts && stall_only_item == null) begin
          wait_is_chosen = 0;
          return;
        end
        if (permits_clock_gating(next.pl_state_sts)) own_clock.need();
        if (!is_wait_over()) return;
        if (is_active(next.pl_state_sts) &&
            (target != StatusActive || stall_only_item != null)) begin
          if (now.lp_stallack !== 0) return;
          next.pl_stallreq = 1;
          change = ChangePhaseWaitingStall;
        end else if ((!permits_clock_gating(next.pl_state_sts) ||
                      own_clock.is_granted()) &&
                     (target == StatusActive || may_leave_for(target))) begin
          // Wait has ended. The time that the packet needs is added to it.
          wait_is_chosen = 1;
          if (target != StatusReset || !config_channel.holds_reset())
            move_to(target);
        end
      end
      ChangePhaseWaitingStall:
        if (now.lp_stallack === 1 && stall_level.may_be_answered()) begin
          change = ChangePhaseStalled;
          cancels_transition = target != StatusActivePmnak &&
                      happens(cfg.carry_on_percent);
          ready_clocks_left = $urandom_range(cfg.ready_after_stallack_most);
          if (target == StatusActivePmnak) draw_pm_wait();
        end
      ChangePhaseStalled: begin
        if (cfg.holds_stall || !is_wait_over()) return;
        if (stays_in_active()) begin
          resume_in_active();
          return;
        end
        if (next.pl_trdy || !may_leave_for(target)) begin
          // Wait has ended, and the rest follows as soon as possible
          change_wait_clocks = 0;
          wait_is_chosen = 1;
          return;
        end
        if (happens(cfg.early_release_percent)) begin
          next.pl_stallreq = 0;
          change = ChangePhaseReleasedEarly;
          change_wait_clocks = cfg.early_release_gap.draw();
          wait_is_chosen = 1;
        end else begin
          move_to(target);
          change = ChangePhaseReleasing;
        end
      end
      ChangePhaseReleasing: release_stall();
      ChangePhaseResuming:
        if (now.lp_stallack === 0 && is_wait_over()) begin
          change = ChangePhaseSettled;
          keeps_ready_after_stall = 0;
          end_lone_stall();

          // Data continues for some time before the next attempt to leave
          // Active
          change_wait_clocks = cfg.carry_on_time.draw();
          wait_is_chosen = 1;
        end
      default: begin
        if (now.lp_stallack !== 0) return;

        // Target may have changed by now, which restarts the sequence
        if (!may_leave_for(target)) change = ChangePhaseSettled;
        else if (is_wait_over()) begin
          move_to(target);
          change = ChangePhaseSettled;
        end
      end
    endcase
  endfunction

  // State can't leave LinkError before the stall has ended
  local function bit is_error_stall_due();
    if (error_stall_wait == 0) return 0;
    if (next.pl_state_sts != StatusLinkError) begin
      error_stall_wait = 0;
      return 0;
    end
    if (error_stall_wait > 1) error_stall_wait--;
    if (error_stall_wait != 1 || now.lp_stallack !== 0) return 0;
    error_stall_wait = 0;
    return 1;
  endfunction

  // Transition that caused the stall may be canceled, or may have to wait
  // for the next stall
  local function bit stays_in_active();
    if (next.pl_state_sts != StatusActive) return 0;
    if (target == StatusActive) return 1;
    return target != StatusActivePmnak && cancels_transition;
  endfunction

  local function void resume_in_active();
    change = ChangePhaseResuming;
    next.pl_stallreq = 0;

    // Upper Layer with a separate data clock can't offer lp_irdy first, as
    // it could not withdraw lp_irdy in time for Reset. The Lower Layer
    // therefore must not wait for lp_irdy.
    shows_ready_once = happens(cfg.ready_once_percent);
    shows_ready_early = shows_ready_once && happens(cfg.early_ready_percent);
    early_ready_wait = $urandom_range(EARLY_READY_WAIT_MOST);
    waits_for_irdy_after_stall = !cfg.has_separate_clocks && !shows_ready_once &&
                     happens(cfg.irdy_first_percent);
    if (cfg.waits_for_hint) begin
      waits_for_irdy_after_stall = 1;
      shows_ready_once = 0;
    end
    keeps_ready_after_stall = !waits_for_irdy_after_stall && !shows_ready_once && $urandom_range(1);
    change_wait_clocks = keeps_ready_after_stall ? 0 : cfg.early_release_gap.draw();
    wait_is_chosen = 1;
  endfunction

  local function bit clock_allows_linkerror();
    if (!permits_clock_gating(next.pl_state_sts) || now.lp_linkerror === 1)
      return 1;
    clock_handshake_pending = 1;
    if (requests_clock_first) own_clock.need();
    return !requests_clock_first || own_clock.is_requested();
  endfunction

  local function void request_pending_clock();
    if (!clock_handshake_pending || next.pl_state_sts != StatusLinkError) return;
    own_clock.need();
    if (!own_clock.is_granted()) return;
    clock_handshake_pending = 0;
    requests_clock_first = $urandom_range(1);
  endfunction

  local function void release_stall();
    if (next.pl_stallreq) begin
      if (now.lp_stallack !== 1) return;
      if (is_wait_over()) next.pl_stallreq = 0;
    end else if (now.lp_stallack === 0) change = ChangePhaseSettled;
  endfunction

  // Draws the wait at the first call and counts it down at the following ones
  local function bit is_wait_over();
    if (!wait_is_chosen) begin
      change_wait_clocks = cfg.transition_delay.draw();
      wait_is_chosen = 1;
    end
    if (change_wait_clocks > 0) begin
      change_wait_clocks--;
      return 0;
    end
    wait_is_chosen = 0;
    return 1;
  endfunction

  local function void draw_pm_wait();
    change_wait_clocks = $urandom_range(
        PM_MICROSECONDS_MOST * cfg.clocks_per_microsecond,
        PM_MICROSECONDS_LEAST * cfg.clocks_per_microsecond);
    wait_is_chosen = 1;
  endfunction

  // Link is already below LinkReset, and these commands don't apply to the
  // next link
  local function void drop_linkreset_commands();
    layer_seq_item waiting[$] = state_items;
    state_items.delete();
    foreach (waiting[i])
      if (waiting[i].operation == LayerOperationEnterState &&
          waiting[i].target == StatusLinkReset)
        waiting[i].finish(StatusDisabled, 1);
      else state_items.push_back(waiting[i]);
    if (command == null || command.target != StatusLinkReset) return;
    command.finish(StatusDisabled, 1);
    command = null;
  endfunction

  local function void move_to(logic [3:0] status);
    if (command != null && command.target == status) begin
      command.finish(status);
      command = null;
    end
    if (status == next.pl_state_sts) return;
    next.pl_state_sts = status;
    if (status == StatusDisabled) drop_linkreset_commands();

    // Stall has fulfilled its purpose and may end together with the state
    if (next.pl_stallreq && now.lp_stallack === 1 &&
        happens(cfg.stall_ends_with_state_percent)) next.pl_stallreq = 0;
    wait_is_chosen = 0;
    waits_for_irdy_after_stall = 0;
    shows_ready_once = 0;
    end_lone_stall(1);
    forget_requests();
    ends_itself = status == StatusLinkReset &&
                  happens(cfg.linkreset_ends_itself_percent);

    // Without this condition, tests that don't use the setting would get
    // different random numbers
    if (cfg.ends_itself_percent != 0 &&
        status inside {StatusLinkReset, StatusDisabled, StatusLinkError} &&
        happens(cfg.ends_itself_percent)) ends_itself = 1;
    if (status == StatusRetrain) begin
      recenter_wait = $urandom_range(cfg.recenter_clocks_most);
      error_pending = 0;
      plan_link_loss(cfg.presence_lost_in_retrain_percent);
    end
    if (status == StatusReset) end_training_error();
    if (status == StatusLinkError) begin
      linkerror_request_seen = 0;
      error_stall_wait = happens(cfg.stall_in_linkerror_percent)
                             ? $urandom_range(ERROR_STALL_MOST, 1) : 0;

      // New error in this clock must not end together with the previous one
      trainerror_may_end = 0;
      next.pl_trainerror |= now.pl_trainerror;
    end
    if (is_link_down(status)) error_pending = 0;
    if (is_link_down(status) && status != StatusReset) begin
      // Without a link the PHY has no remote to inform
      if (link != LinkPhaseIdle) link_down_start_time = $realtime;
      link_loss_planned = 0;
      late_presence_wait = 0;
      if (link == LinkPhaseTraining && next.pl_phyinrecenter && !may_train_in(status) &&
          happens(cfg.late_presence_percent))
        late_presence_wait = $urandom_range(LATE_PRESENCE_MOST, 1);
    end
  endfunction

  // Error reported in the same clock in which LinkError ends is a new one
  local function void end_training_error();
    if (!now.pl_trainerror) return;
    trainerror_wait = cfg.transition_delay.draw();
    if (trainerror_wait == 0) next.pl_trainerror = 0;
    trainerror_may_end = next.pl_trainerror;
  endfunction

  local function void step_ready();
    bit is_draining = next.pl_state_sts == StatusLinkError &&
                      next.pl_stallreq && now.lp_stallack === 0;
    bit is_open = is_active(next.pl_state_sts) &&
                  (change inside {ChangePhaseSettled, ChangePhaseWaitingStall} ||
                   change == ChangePhaseResuming && keeps_ready_after_stall ||
                   change == ChangePhaseStalled && ready_clocks_left != 0);
    bit is_early = change == ChangePhaseResuming && shows_ready_early &&
                   shows_ready_once;
    if (ready_once_done) early_ready_clocks += now.lp_stallack === 1;
    ready_once_done = 0;
    if (ready_clocks_left != 0) ready_clocks_left--;
    if (is_early && early_ready_wait != 0) begin
      early_ready_wait--;
      is_early = 0;
    end

    // Offered Flit has to finish before the next stall can be acknowledged
    if (change inside {ChangePhaseSettled, ChangePhaseWaitingStall} && now.lp_irdy === 1)
      waits_for_irdy_after_stall = 0;
    if (cfg.has_separate_clocks && waits_by_setting && !cfg.waits_for_hint)
      waits_for_irdy_after_stall = 0;
    waits_by_setting = cfg.waits_for_hint;
    if (waits_for_irdy_after_stall || closing_ready) is_open = 0;
    next.pl_trdy = is_early ||
                   (is_open || is_draining) && happens(cfg.ready_percent);
    if (shows_ready_once && next.pl_trdy) begin
      shows_ready_once = 0;
      waits_for_irdy_after_stall = 1;
      lone_ready_clocks++;
      ready_once_done = 1;
    end
  endfunction

  protected virtual function void step_data();
    bit was_seen = now.pl_valid && is_receiver_open(now);
    bit error_was_up = next.pl_error;
    next.pl_valid = 0;
    next.pl_error = 0;
    if (was_seen && flit != null) void'(finish_beat());
    if (!is_receiver_open(next)) begin
      abandon_flit();
      if (has_framing_error()) drop_error_report();
      return;
    end
    if (has_framing_error() && takes_new_flits() && may_show_error()) begin
      show_framing_error();
      return;
    end
    if (error_pending) begin
      if (error_was_up && is_error_continued()) show_error_again();
      return;
    end
    if (flit == null && !(takes_new_flits() && permission.sends_data &&
                          take_flit())) return;
    if (flit.is_error_alone) begin
      show_lone_error();
      return;
    end
    next.pl_valid = happens(cfg.valid_percent);
    next.pl_error = next.pl_valid && flit.has_error;
  endfunction

  // Hook for a test that controls the time of the error
  protected virtual function bit may_show_error();
    return 1;
  endfunction

  local function bit has_framing_error();
    return error_report != null &&
           error_report.reported_error == LayerReportedErrorFraming;
  endfunction

  // Error that the PHY below reported, forwarded in place of a word
  local function void show_lone_error();
    next.pl_error = 1;
    flit.finish(now.pl_state_sts);
    flit = null;
  endfunction

  // Error may hit a Flit, and all following data is lost until the link has
  // retrained. The PHY may drop the corrupted word and show only the error.
  local function void show_framing_error();
    next.pl_error = 1;
    next.pl_valid = flit != null && happens(cfg.framing_error_words_percent);
    error_pending = 1;
    draw_error_length();
    abandon_flit();
    error_report.finish(next.pl_state_sts);
    error_report = null;
  endfunction

  local function void draw_error_length();
    error_clocks_remaining = $urandom_range(1) ? 0 : $urandom_range(
                            cfg.framing_error_most - 1);
    error_until_state_exit = happens(cfg.framing_error_to_end_percent);
    error_end_required = 0;
  endfunction

  local function bit is_error_continued();
    if (error_end_required) return 0;
    if (error_until_state_exit) return 1;
    if (error_clocks_remaining == 0) return 0;
    error_clocks_remaining--;
    return 1;
  endfunction

  // "Once pl_error is asserted, pl_valid should not be asserted (without
  // pl_error assertion in the same cycle)", so valid data is legal together
  // with pl_error
  local function void show_error_again();
    next.pl_error = 1;
    next.pl_valid = happens(cfg.framing_error_words_percent);
    if (!next.pl_valid) return;
    for (int unsigned i = 0; i < cfg.data_bytes; i++)
      next_data[BITS_PER_BYTE*i+:BITS_PER_BYTE] = $urandom();
  endfunction

  // "It is permitted to de-assert at the same clock edge where the state
  // transitions away from Active state". With a separate data clock pl_error
  // can't fall at that exact edge, so it ends just before.
  local function bit error_falls_with_state();
    error_end_required = 1;
    return !cfg.has_separate_clocks;
  endfunction

  // Conditions for a training without a clock request
  local function bit may_fake_training();
    return permits_clock_gating(now.pl_state_sts) && !now.pl_clk_req &&
           !next.pl_clk_req && link == LinkPhaseIdle && went_down;
  endfunction

  protected virtual function bit apply_fault(layer_error_e error,
                                             ref layer_pins_s pins);
    logic [3:0] status = now.pl_state_sts;
    case (error)
      LayerErrorUndefinedStatus: begin
        if (status != StatusRetrain) return 0;
        pins.pl_state_sts = 4'b0010;
      end
      LayerErrorIllegalTransition: begin
        if (status != StatusRetrain) return 0;
        pins.pl_state_sts = StatusReset;
      end
      LayerErrorActiveWithoutPresence: begin
        if (status != StatusReset || !active_after_nop ||
            now.pl_inband_pres || !now.pl_clk_req || now.lp_clk_ack !== 1)
          return 0;
        pins.pl_state_sts = StatusActive;
        pins.pl_inband_pres = 0;
      end
      LayerErrorActiveUnrequested: begin
        if (status != StatusReset || active_after_nop ||
            now.lp_state_req !== RequestNop || !now.pl_clk_req ||
            now.lp_clk_ack !== 1) return 0;
        pins.pl_state_sts = StatusActive;
        pins.pl_inband_pres = 1;
      end
      LayerErrorRetrainExitUnrequested: begin
        if (status != StatusRetrain || active_after_nop) return 0;
        pins.pl_state_sts = StatusActive;
      end
      LayerErrorPmnakUnrequested: begin
        if (status != StatusActive || now.lp_state_req !== RequestActive)
          return 0;
        pins.pl_state_sts = StatusActivePmnak;
      end
      LayerErrorPmnakExitUnrequested: begin
        if (status != StatusActivePmnak ||
            now.lp_state_req === RequestActive) return 0;
        pins.pl_state_sts = StatusActive;
      end
      LayerErrorPmUnrequested: begin
        if (change != ChangePhaseStalled || now.lp_state_req === RequestL1 ||
            pins.pl_state_sts != StatusActive) return 0;
        pins.pl_state_sts = StatusL1;
        pins.pl_valid = 0;
        pins.pl_error = 0;
      end
      LayerErrorLinkErrorLeftWhileRequested: begin
        if (status != StatusLinkError || now.lp_linkerror !== 1) return 0;
        pins.pl_state_sts = StatusReset;
        pins.pl_trdy = 0;
      end
      LayerErrorLinkErrorLeftEarly: begin
        if (status != StatusLinkError || now.lp_linkerror !== 0 ||
            now.pl_trdy || !now.pl_clk_req || now.lp_clk_ack !== 1) return 0;
        pins.pl_state_sts = StatusReset;
      end
      LayerErrorStallRequestDropped: begin
        if (!now.pl_stallreq || now.lp_stallack !== 0) return 0;
        pins.pl_stallreq = 0;
      end
      LayerErrorStallRequestTooEarly: begin
        if (now.pl_stallreq || next.pl_stallreq || now.lp_stallack !== 1)
          return 0;
        pins.pl_stallreq = 1;
      end
      LayerErrorStallRequestOutOfActive: begin
        if (is_active(status) || is_active(next.pl_state_sts) ||
            status == StatusLinkError ||
            next.pl_state_sts == StatusLinkError ||
            now.pl_stallreq || now.lp_stallack !== 0) return 0;
        pins.pl_stallreq = 1;
      end
      LayerErrorStallRequestInLinkError: begin
        if (status != StatusLinkError || next.pl_state_sts != status ||
            now.pl_stallreq || now.lp_stallack !== 0) return 0;
        pins.pl_stallreq = 1;
      end
      LayerErrorActiveLeftWithoutStall: begin
        if (status != StatusActive || pins.pl_state_sts != StatusActive ||
            change != ChangePhaseSettled || !may_leave_for(StatusRetrain)) return 0;

        // Link really enters this state, as an immediate return would break
        // another rule
        move_to(StatusRetrain);
        next.pl_trdy = 0;
        next.pl_valid = 0;
        next.pl_error = 0;
        pins.pl_state_sts = StatusRetrain;
        pins.pl_trdy = 0;
        pins.pl_valid = 0;
        pins.pl_error = 0;
      end
      LayerErrorDataRefusedInStall: begin
        if (!now.pl_stallreq || !next.pl_stallreq || now.lp_stallack !== 0 ||
            now.lp_valid !== 1 || now.lp_irdy !== 1) begin
          clocks_refused = 0;
          return 0;
        end
        pins.pl_trdy = 0;
        clocks_refused++;
        return clocks_refused > cfg.stall_accept_clocks;
      end
      LayerErrorStateChangedTwiceInStall: begin
        if (change != ChangePhaseReleasing || now.lp_stallack !== 1 ||
            !(status inside {StatusRetrain, StatusLinkReset}) ||
            next.pl_state_sts != status) return 0;

        // Link really enters this state, as an immediate return would break
        // another rule
        move_to(StatusDisabled);
        pins.pl_state_sts = StatusDisabled;
      end
      LayerErrorReadyOutsideActive: begin
        if (is_active(next.pl_state_sts)) return 0;
        pins.pl_trdy = 1;
      end
      LayerErrorValidOutsideActive: begin
        if (is_active(next.pl_state_sts)) return 0;
        pins.pl_valid = 1;
      end
      LayerErrorPlErrorOutsideActive: begin
        if (is_active(next.pl_state_sts)) return 0;
        pins.pl_error = 1;
      end
      LayerErrorValidAfterError: begin
        if (!error_pending || next.pl_error || !is_active(next.pl_state_sts))
          return 0;
        pins.pl_valid = 1;
      end
      LayerErrorTrainErrorDropped: begin
        if (!now.pl_trainerror || !next.pl_trainerror ||
            pins.pl_state_sts == StatusReset) return 0;
        pins.pl_trainerror = 0;
      end
      LayerErrorTrainErrorWithoutLinkError: begin
        // Pin rises in Reset and falls one clock later
        if (next.pl_trainerror || pins.pl_state_sts != StatusReset) begin
          trainerror_is_false = 0;
          return 0;
        end
        trainerror_is_false = !trainerror_is_false;
        pins.pl_trainerror = trainerror_is_false;
        return !trainerror_is_false;
      end
      LayerErrorPresenceDropped: begin
        // Link stays up afterwards, which makes the fall illegal
        if (status != StatusRetrain || pins.pl_state_sts != StatusRetrain ||
            !active_after_nop || command != null) return 0;
        pins.pl_inband_pres = 0;
      end
      LayerErrorPresenceHeldWhenDown: begin
        // Pin stays asserted until the link is back in Active, which proves
        // that there was a second link. In Reset the pin may fall after a
        // training that never led to a link.
        if (now.pl_inband_pres && !next.pl_inband_pres &&
            now.pl_state_sts !== StatusReset) presence_is_stuck = 1;
        if (!presence_is_stuck) return 0;
        pins.pl_inband_pres = 1;
        return pins.pl_state_sts == StatusActive;
      end
      LayerErrorTrainingGap: begin
        if (now.pl_inband_pres || !next.pl_inband_pres ||
            pins.pl_state_sts != StatusReset) return 0;
        pins.pl_inband_pres = 0;
      end
      LayerErrorMaximumSpeedChanged: begin
        if (!is_active(status)) return 0;
        pins.pl_max_speedmode = !next.pl_max_speedmode;
      end
      LayerErrorUndefinedLinkWidth: begin
        if (status != StatusReset || next.pl_state_sts != StatusActive)
          return 0;
        pins.pl_lnk_cfg = 3'b111;
      end
      LayerErrorClockRequestDropped: begin
        if (!now.pl_clk_req || now.lp_clk_ack !== 0) return 0;
        pins.pl_clk_req = 0;
      end
      LayerErrorClockRequestTooEarly: begin
        if (now.pl_clk_req || now.lp_clk_ack !== 1) return 0;
        pins.pl_clk_req = 1;
      end
      LayerErrorWakeAcknowledgeUnrequested: begin
        if (now.lp_wake_req !== 0 || now.pl_wake_ack) return 0;
        pins.pl_wake_ack = 1;
      end
      LayerErrorWakeAcknowledgeDropped: begin
        if (now.lp_wake_req !== 1 || !now.pl_wake_ack) return 0;
        pins.pl_wake_ack = 0;
      end
      LayerErrorResetLeftWithoutClock: begin
        if (status != StatusReset || now.pl_clk_req) return 0;
        pins.pl_state_sts = StatusLinkReset;
      end
      LayerErrorPresenceWithoutClock: begin
        if (status != StatusReset || !active_after_nop || !now.pl_clk_req ||
            now.pl_inband_pres || now.lp_clk_ack !== 0) return 0;
        pins.pl_state_sts = StatusActive;
        pins.pl_inband_pres = 1;
      end
      LayerErrorRecenterWithoutClock: begin
        // Between two trainings the pin has to be low, so this one lasts one
        // clock
        if (!may_fake_training() || now.lp_clk_ack !== 0) return 0;
        pins.pl_phyinrecenter = 1;
      end
      LayerErrorRecenterLosesClock: begin
        // Asserted from before the fall of the acknowledge until one clock
        // after it
        if (!may_fake_training()) false_training_active = 0;
        else if (now.lp_clk_ack === 1) false_training_active = 1;
        pins.pl_phyinrecenter |= false_training_active;
        if (!false_training_active || now.lp_clk_ack !== 0) return 0;
        false_training_active = 0;
      end
      LayerErrorRecenterTooShort: begin
        // Level ends before the old acknowledge falls, and no clock request
        // follows
        if (!may_fake_training() || now.lp_clk_ack !== 1) return 0;
        pins.pl_phyinrecenter = 1;
        own_clock.hold_back(SHORT_RECENTER_CLOCKS);
      end
      LayerErrorLinkErrorWithoutClock: begin
        if (status != StatusReset || now.pl_clk_req || next.pl_clk_req)
          return 0;
        pins.pl_state_sts = StatusLinkError;
      end
      LayerErrorReportWithoutClock: begin
        if (!permits_clock_gating(status) || now.pl_clk_req || next.pl_clk_req)
          return 0;
        pins.pl_cerror = 1;
      end
      LayerErrorRetimerCredit: pins.pl_retimer_crd = 1;
      LayerErrorUnknownPin: pins.pl_inband_pres = 1'bx;
      LayerErrorUnknownDataBit: begin
        if (!next.pl_valid || next.pl_error || !is_active(next.pl_state_sts))
          return 0;
        hide_data_bit();
      end
      LayerErrorPinHighOutOfReset: begin
        if (!in_reset()) return 0;

        // Start of Reset is not announced, so the pin stays asserted until
        // then
        pins.pl_inband_pres = 1;
        return 0;
      end
      LayerErrorConfigWithoutClock: begin
        if (now.pl_clk_req || next.pl_clk_req) return 0;

        // Completion needs no credit, so only the clock is missing
        pins.pl_cfg_vld = 1;
        pins.pl_cfg = SidebandOpcodeCompletionWithoutData;
      end
      LayerErrorConfigPhaseMissing: begin
        if (!now.pl_cfg_vld || !next.pl_cfg_vld) return 0;
        pins.pl_cfg_vld = 0;
      end
      LayerErrorConfigCreditSurplus: begin
        if (!own_clock.is_granted() || !next.pl_clk_req) return 0;
        pins.pl_cfg_crd = 1;
      end
      LayerErrorConfigCreditNotReturned: begin
        if (!next.pl_cfg_crd) return 0;
        pins.pl_cfg_crd = 0;
      end
      default:
        `uvm_fatal("item", {"not a fault of the Lower Layer: ", error.name()})
    endcase
    return 1;
  endfunction
endclass
