// Models the Upper Layer, which is the Adapter on RDI and the Protocol Layer on
// FDI
class layer_upper_driver #(type vif_t = int) extends layer_driver #(vif_t);
  `uvm_component_param_utils(layer_upper_driver #(vif_t))

  protected layer_acknowledger stall_answer;

  // State that the link should reach, and the item that requested it
  local state_request_e goal;
  local layer_seq_item goal_item;
  local int unsigned request_wait_clocks;

  // State in the previous clock, and whether NOP was driven since that
  // state was entered. Some requests only count after a change from NOP.
  protected logic [3:0] last_status;
  protected bit left_linkerror;
  protected int unsigned clocks_in_status;

  // First clock after LinkError in which data violates the rule
  localparam int unsigned CLOCKS_TOO_LATE = 2;
  protected bit nop_shown;

  // Before the first training, an Adapter that gates its clock only requests
  // Active on a link that is present. After a link went down, the request
  // itself starts the training.
  protected bit may_start_training;

  local layer_seq_item link_error;
  local int unsigned link_error_hold;

  // Word that is offered now has an unknown bit
  local bit has_unknown_bit;

  local bit link_error_is_pulse;
  local int unsigned irdy_lead;

  // Remaining time for which a word stays offered after Active
  localparam int unsigned HOLDS_TO_RESET = '1;
  local int unsigned word_hold_clocks;
  local int unsigned reset_hold_clocks;
  local int unsigned clocks_held;
  local bit was_failed;

  // After a stall only pl_trdy shows whether the link stays in Active
  local bit waits_for_ready;
  local bit was_stalled;

  localparam int unsigned IRDY_LEAD_MOST = 3;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    stall_answer = layer_acknowledger::type_id::create("stall_answer");
    super.build_phase(phase);
    stall_answer.answer_delay = cfg.acknowledge_delay;
  endfunction

  protected virtual task wait_clock();
    @(layer_vif.upper_cb);
  endtask

  protected virtual function bit in_reset();
    return layer_vif.upper_cb.reset !== 0;
  endfunction

  // Driver uses the values it drove last for its own pins, so an injected
  // fault doesn't disturb its state machines
  protected virtual function void sample_pins();
    layer_pins_s pins = layer_vif.upper_cb.pins;
    now = next;
    now.pl_trdy = pins.pl_trdy;
    now.pl_state_sts = pins.pl_state_sts;
    now.pl_inband_pres = pins.pl_inband_pres;
    now.pl_phyinrecenter = pins.pl_phyinrecenter;
    now.pl_stallreq = pins.pl_stallreq;
    now.pl_clk_req = pins.pl_clk_req;
    now.pl_wake_ack = pins.pl_wake_ack;
    now.pl_cfg_vld = pins.pl_cfg_vld;
    now.pl_cfg_crd = pins.pl_cfg_crd;
    now.pl_cfg = pins.pl_cfg;
  endfunction

  protected virtual task drive_data_clocks();
    forever begin
      layer_pins_s pins;
      @(layer_vif.upper_transmit_cb);
      pins = layer_vif.upper_transmit_cb.pins;
      now = next;
      now.pl_trdy = pins.pl_trdy;
      now.pl_state_sts = pins.pl_state_sts;
      now.pl_stallreq = pins.pl_stallreq;
      if (!in_reset()) step_data_engines();
      drive_data_pins(next);
    end
  endtask

  protected virtual function void drive_control_pins(layer_pins_s pins);
    layer_vif.upper_cb.lp_retimer_crd <= pins.lp_retimer_crd;
    layer_vif.upper_cb.lp_state_req <= pins.lp_state_req;
    layer_vif.upper_cb.lp_linkerror <= pins.lp_linkerror;
    layer_vif.upper_cb.lp_clk_ack <= pins.lp_clk_ack;
    layer_vif.upper_cb.lp_wake_req <= pins.lp_wake_req;
    layer_vif.upper_cb.lp_cfg_vld <= pins.lp_cfg_vld;
    layer_vif.upper_cb.lp_cfg_crd <= pins.lp_cfg_crd;
    layer_vif.upper_cb.lp_cfg <= pins.lp_cfg;
  endfunction

  protected virtual function void drive_data_pins(layer_pins_s pins);
    layer_vif.upper_transmit_cb.lp_irdy <= pins.lp_irdy;
    layer_vif.upper_transmit_cb.lp_valid <= pins.lp_valid;
    layer_vif.upper_transmit_cb.lp_data <= next_data ^ data_fault;
    stall_level.percent = cfg.breaks_stall_percent;
    layer_vif.upper_transmit_cb.lp_stallack <=
        stall_level.show(pins.lp_stallack, now.pl_stallreq === 1);
  endfunction

  protected virtual function void restart();
    super.restart();
    stall_answer.restart();
    if (goal_item != null) goal_item.finish(StatusReset, 1);
    if (link_error != null) link_error.finish(StatusReset, 1);
    goal_item = null;
    link_error = null;
    goal = RequestNop;
    last_status = StatusReset;
    nop_shown = 0;
    may_start_training = happens(cfg.first_request_percent);
    word_hold_clocks = 0;
    was_failed = 0;
    next.lp_wake_req = own_clock.request;
  endfunction

  protected virtual function void accept_state_item(layer_seq_item item);
    if (item.operation == LayerOperationRaiseLinkError && cfg.raises_error_at_once)
      state_items.push_front(item);
    else if (item.operation inside {LayerOperationRequestState, LayerOperationRaiseLinkError})
      state_items.push_back(item);
    else
      `uvm_fatal("item", {"not for the Upper Layer: ", item.convert2string()})
  endfunction

  protected virtual function void step_engines();
    own_clock.observe(now.pl_wake_ack);
    if (cfg.keeps_clock_when_up && !permits_clock_gating(now.pl_state_sts))
      own_clock.need();
    step_clock_items();
    note_status();
    step_link_error();
    step_request();
    if (!cfg.has_separate_clocks) step_data_engines();

    // Register accesses and their credits use the link while it trains. A
    // completion that the remote has not received by then has no use on the
    // next link.
    if (cfg.drops_old_messages && now.pl_inband_pres !== 1 &&
        now.pl_phyinrecenter !== 1)
      config_channel.drop_messages(now.pl_state_sts, 1);
    config_channel.step(own_clock, now.pl_cfg_vld, now.pl_cfg, now.pl_cfg_crd,
                        now.pl_state_sts);
    clock_answer.step(now.pl_clk_req);
    own_clock.settle();
    next.lp_cfg_vld = config_channel.valid;
    next.lp_cfg = config_channel.phase;
    next.lp_cfg_crd = config_channel.credit;
    next.lp_clk_ack = clock_answer.acknowledge;
    next.lp_wake_req = own_clock.request;
  endfunction

  protected virtual function void step_data_engines();
    step_data();
    step_stall();
  endfunction

  local function void note_status();
    if (now.pl_state_sts !== last_status) begin
      nop_shown = 0;
      left_linkerror = last_status == StatusLinkError;
      clocks_in_status = 0;
      last_status = now.pl_state_sts;
      start_state();
      if (is_link_down(last_status) && last_status != StatusReset)
        may_start_training = 1;
    end
    clocks_in_status++;
    if (is_active(last_status)) may_start_training = 0;
    if (now.lp_state_req == RequestNop) nop_shown = 1;

    // Item for Retrain may be ended by an error. The link still must not
    // pass through Retrain a second time.
    if (goal_item != null || is_pass_through(goal)) check_goal();
    if (goal_item != null && is_overtaken()) begin
      goal_item.finish(last_status, 1);
      goal_item = null;
    end
    if (goal_item == null && link_error == null && state_items.size() != 0)
      take_state_item();
  endfunction

  // For choices that a layer makes once in each state
  protected virtual function void start_state();
  endfunction

  // Request for Active may be replaced by a higher one while the link trains,
  // and by LinkError at any time. After LinkError the latest request counts.
  // Only a PM request has to stay asserted. Disabled has priority over
  // LinkReset, so it may replace that request even in Active.
  local function bit is_overtaken();
    if (state_items.size() == 0) return 0;
    if (last_status == StatusLinkError) return 1;
    if (state_items[0].takes_back)
      return last_status inside {StatusReset, StatusRetrain,
                                 StatusLinkReset} ||
             last_status == StatusActive &&
             (goal == RequestRetrain ||
              goal == RequestLinkReset &&
              state_items[0].goal == RequestDisabled);
    if (state_items[0].operation == LayerOperationRaiseLinkError &&
        (goal == RequestActive || cfg.raises_error_at_once)) return 1;
    if (goal != RequestActive) return 0;
    return last_status inside {StatusReset, StatusRetrain} &&
           state_items[0].goal inside {RequestLinkReset, RequestDisabled};
  endfunction

  local function void take_state_item();
    layer_seq_item item = state_items.pop_front();
    if (item.operation == LayerOperationRaiseLinkError) begin
      link_error = item;
      link_error_hold = item.clocks;
      link_error_is_pulse = happens(cfg.linkerror_pulse_percent);
    end else begin
      goal_item = item;
      goal = item.goal;
      check_goal();
    end
  endfunction

  // Item ends once the link is up, or in a state in which the request has
  // no meaning
  local function void check_goal();
    bit is_resolved;
    case (goal)
      RequestNop:     is_resolved = 1;
      RequestActive:  is_resolved = last_status == StatusActive;
      RequestRetrain: is_resolved = last_status == StatusRetrain;
      RequestL1, RequestL2:
        is_resolved = is_power_management(last_status) ||
                      last_status == StatusActivePmnak;
      RequestLinkReset:
        is_resolved = last_status inside {StatusLinkReset, StatusDisabled};
      default:          is_resolved = last_status == StatusDisabled;
    endcase
    if (goal != RequestActive && next.lp_state_req == goal &&
        last_status == StatusLinkError) is_resolved = 1;
    if (is_pass_through(goal) && last_status != StatusReset &&
        is_link_down(last_status)) is_resolved = 1;
    if (!is_resolved) return;
    if (goal_item != null) goal_item.finish(last_status);
    goal_item = null;
    if (is_pass_through(goal)) goal = RequestActive;
  endfunction

  // Temporary states, after which the link returns to Active
  local function bit is_pass_through(state_request_e goal);
    return goal inside {RequestRetrain, RequestL1, RequestL2};
  endfunction

  local function void step_request();
    logic [3:0] status = last_status;
    logic [3:0] wanted = choose_permitted(status);

    // Lower Layer needs its clock until the state has changed
    if (permits_clock_gating(status) && next.lp_state_req != RequestNop &&
        next.lp_state_req == wanted && !is_reached(status, wanted))
      own_clock.need();
    if (wanted == next.lp_state_req) begin
      request_wait_clocks = 0;
      return;
    end
    if (request_wait_clocks == 0)
      request_wait_clocks = 1 + (status == StatusActivePmnak ?
                          cfg.refusal_delay.draw() : cfg.request_delay.draw());
    if (request_wait_clocks > 1) begin
      request_wait_clocks--;
      return;
    end
    if (permits_clock_gating(status) && wanted != RequestNop) begin
      own_clock.need();
      if (!own_clock.is_requested()) return;
    end
    next.lp_state_req = wanted;
    request_wait_clocks = 0;
  endfunction

  local function bit is_reached(logic [3:0] status, logic [3:0] request);
    return status == StatusLinkReset && request == RequestLinkReset ||
           status == StatusDisabled && request == RequestDisabled;
  endfunction

  local function logic [3:0] choose_permitted(logic [3:0] status);
    logic [3:0] wanted = choose_request(status);
    if (wanted == RequestActive && !is_active(status) &&
        !permission.asks_for_active) return RequestNop;
    return wanted;
  endfunction

  local function logic [3:0] choose_request(logic [3:0] status);
    bit leads_down = goal inside {RequestLinkReset, RequestDisabled};
    case (status)
      StatusReset: begin
        logic [3:0] wanted = leads_down ? goal : RequestActive;
        if (!nop_shown || goal == RequestNop) return RequestNop;

        // Only a change from NOP counts, so an older request has to be removed
        // first
        if (!(next.lp_state_req inside {RequestNop, wanted}))
          return RequestNop;
        return leads_down || may_ask_for_active() ? wanted : RequestNop;
      end
      StatusActive: begin
        // PM request stays asserted until the link has resolved it
        if (requests_power_management(next.lp_state_req))
          return next.lp_state_req;

        // No data may be pending when the link is requested to enter a PM state
        if (requests_power_management(goal) && flit != null)
          return next.lp_state_req;
        return goal;
      end
      StatusActivePmnak: return RequestActive;
      StatusRetrain: begin
        if (leads_down) return goal;
        return nop_shown && goal != RequestNop ? RequestActive : RequestNop;
      end
      StatusLinkReset:
        if (goal == RequestLinkReset || leads_down) return goal;
      StatusDisabled:
        if (leads_down) return next.lp_state_req;
      StatusLinkError:
        if (leads_down && cfg.asks_down_in_linkerror) return goal;
      default: ;
    endcase
    return goal == RequestNop ? RequestNop : RequestActive;
  endfunction

  protected virtual function bit may_ask_for_active();
    return now.pl_inband_pres === 1 || may_start_training;
  endfunction

  local function void step_link_error();
    if (link_error == null) return;
    if (!next.lp_linkerror) begin
      if (permits_clock_gating(last_status)) begin
        // Lower Layer with a gated clock can't sample a pulse
        if (!cfg.wakes_partner_for_pulse) link_error_is_pulse = 0;
        own_clock.need();
        if (!own_clock.is_requested()) return;
        if (link_error_is_pulse && !own_clock.is_granted()) return;
      end
      next.lp_linkerror = 1;
    end else if (link_error_is_pulse) begin
      next.lp_linkerror = 0;
      link_error.finish(last_status);
      link_error = null;
    end else if (last_status != StatusLinkError) begin
      if (permits_clock_gating(last_status)) own_clock.need();
    end else if (link_error_hold > 0) link_error_hold--;
    else begin
      next.lp_linkerror = 0;
      link_error.finish(last_status);
      link_error = null;
    end
  endfunction

  local function void step_data();
    bit is_open = is_active(now.pl_state_sts);
    if (!is_open && holds_into_linkerror()) return;
    if (flit != null && !is_open) begin
      put_away_flit();
      next.lp_valid = 0;
      next.lp_irdy = 0;
    end
    if (now.lp_valid && now.lp_irdy && now.pl_trdy === 1 && flit != null)
      if (finish_beat()) begin
        next.lp_valid = 0;
        next.lp_irdy = 0;
      end
    if (flit != null) return;
    note_stall(is_open);
    if (!is_open || now.pl_stallreq !== 0 ||
        now.lp_stallack || waits_for_power_management()) begin
      next.lp_irdy = 0;
      return;
    end

    // With a separate data clock lp_irdy could not be withdrawn in time for
    // Reset, so the driver waits for pl_trdy without offering a word
    if (waits_for_ready) begin
      next.lp_irdy = !cfg.has_separate_clocks;
      return;
    end
    if (data_items.size() == 0) begin
      next.lp_irdy = 0;
      return;
    end

    // lp_irdy may be asserted before the data as a hint to the Lower Layer
    if (irdy_lead > 0) begin
      irdy_lead--;
      next.lp_irdy = 1;
    end else if (take_flit()) begin
      next.lp_valid = 1;
      next.lp_irdy = 1;
      irdy_lead = $urandom_range(1) ? $urandom_range(IRDY_LEAD_MOST) : 0;
    end
  endfunction

  // Word offered at the start of LinkError stays for some time unless the
  // Lower Layer accepts it. It is removed at the latest a few clocks into the
  // following Reset.
  local function bit holds_into_linkerror();
    bit is_failed = now.pl_state_sts === StatusLinkError;
    if (is_failed && !was_failed)
      word_hold_clocks = next.lp_irdy && happens(cfg.holds_word_percent)
                      ? draw_word_hold() : 0;
    if (!is_failed && was_failed && word_hold_clocks != 0) begin
      word_hold_clocks = HOLDS_TO_RESET;
      reset_hold_clocks = $urandom_range(cfg.data_clocks_after_linkerror, 1);
      clocks_held = 0;
    end
    was_failed = is_failed;
    if (word_hold_clocks == 0 || !(now.pl_state_sts inside {StatusLinkError,
                                                     StatusReset})) begin
      word_hold_clocks = 0;
      return 0;
    end

    // Spec's "few clocks" refer to a single clock. Both the control clock
    // and the data clock have to meet the limit, as a slow data clock could
    // otherwise extend the hold into the next link.
    clocks_held++;
    if (!is_failed && (clocks_held > cfg.data_clocks_after_linkerror ||
                       last_status == StatusReset &&
                       clocks_in_status >= reset_hold_clocks)) word_hold_clocks = 0;

    // Flit that ends in LinkError is not counted, and its last beat is
    // removed
    if (now.lp_valid && now.lp_irdy && now.pl_trdy === 1 && flit != null) begin
      if (beat + 1 == cfg.flit_beats) word_hold_clocks = 0;
      else void'(finish_beat());
    end

    // lp_irdy without a word would delay the stall acknowledge forever
    if (flit == null && now.pl_stallreq === 1) word_hold_clocks = 0;
    if (word_hold_clocks inside {0, HOLDS_TO_RESET}) return word_hold_clocks != 0;
    word_hold_clocks--;
    return word_hold_clocks != 0;
  endfunction

  local function int unsigned draw_word_hold();
    if ($urandom_range(1)) return HOLDS_TO_RESET;
    return $urandom_range(cfg.word_hold_most, 1);
  endfunction

  // Drawn once for each stall
  local function void note_stall(bit is_open);
    if (!is_open) waits_for_ready = 0;
    else if (now.lp_stallack) begin
      if (!was_stalled)
        waits_for_ready = happens(cfg.irdy_after_stall_percent);
    end else if (now.pl_trdy === 1) waits_for_ready = 0;
    was_stalled = is_open && now.lp_stallack;
  endfunction

  // Without a link the rest of the Flit can't be sent
  local function void put_away_flit();
    if (cfg.loses_no_data && !is_link_down(now.pl_state_sts)) begin
      data_items.push_front(flit);
      flit = null;
    end else abandon_flit();
  endfunction

  local function bit waits_for_power_management();
    return requests_power_management(goal) ||
           requests_power_management(next.lp_state_req);
  endfunction

  local function void step_stall();
    stall_answer.step(now.pl_stallreq, flit == null && !next.lp_irdy);
    next.lp_stallack = stall_answer.acknowledge;
  endfunction

  protected virtual function bit apply_fault(layer_error_e error,
                                             ref layer_pins_s pins);
    logic [3:0] status = last_status;
    case (error)
      LayerErrorUndefinedRequest: begin
        if (!is_active(status) || now.lp_state_req != RequestActive) return 0;
        pins.lp_state_req = 4'b0010;
      end
      LayerErrorRequestSkipsNop: begin
        if (status != StatusReset || now.lp_state_req != RequestActive ||
            !next.lp_wake_req) return 0;
        pins.lp_state_req = RequestLinkReset;
      end
      LayerErrorDataAfterActive: begin
        // Only early in LinkError, as the state must not reach Reset in the
        // meantime
        if (status != StatusLinkError || nop_shown || now.pl_stallreq ||
            now.lp_stallack) return 0;
        pins.lp_irdy = 1;
        pins.lp_valid = 1;
      end
      LayerErrorPmRequestWithdrawn: begin
        if (status != StatusActive ||
            !requests_power_management(now.lp_state_req)) return 0;
        pins.lp_state_req = RequestActive;
      end
      LayerErrorPmnakNotAnswered: begin
        if (status != StatusActivePmnak ||
            !requests_power_management(now.lp_state_req)) return 0;
        pins.lp_state_req = RequestNop;
      end
      LayerErrorStallAcknowledgeUnrequested: begin
        if (now.pl_stallreq !== 0 || now.lp_stallack || flit != null) return 0;
        pins.lp_stallack = 1;
      end
      LayerErrorStallAcknowledgeDropped: begin
        if (!now.lp_stallack || now.pl_stallreq !== 1) return 0;
        pins.lp_stallack = 0;
      end
      LayerErrorStallAcknowledgeInFlit: begin
        if (flit == null || beat == 0 || now.pl_stallreq !== 1) return 0;
        pins.lp_stallack = 1;
        pins.lp_valid = 0;
        pins.lp_irdy = 0;
      end
      LayerErrorDataWhileStalled: begin
        if (!now.lp_stallack || !next.lp_stallack) return 0;
        pins.lp_valid = 1;
        pins.lp_irdy = 1;
      end
      LayerErrorFlitWithBubble: begin
        if (flit == null || !now.lp_valid || now.pl_trdy !== 0 ||
            !is_active(now.pl_state_sts)) return 0;
        pins.lp_valid = 0;
      end
      LayerErrorReadyForDataInReset: begin
        if (status != StatusReset || may_start_training) return 0;
        pins.lp_irdy = 1;
      end
      LayerErrorReadyLongAfterLinkError: begin
        if (status != StatusReset || !left_linkerror ||
            clocks_in_status != cfg.data_clocks_after_linkerror +
                                CLOCKS_TOO_LATE) return 0;
        pins.lp_irdy = 1;
      end
      LayerErrorWakeRequestDropped: begin
        if (!now.lp_wake_req || now.pl_wake_ack !== 0) return 0;
        pins.lp_wake_req = 0;
      end
      LayerErrorWakeRequestTooEarly: begin
        if (now.lp_wake_req || now.pl_wake_ack !== 1) return 0;
        pins.lp_wake_req = 1;
      end
      LayerErrorClockAcknowledgeUnrequested: begin
        if (now.pl_clk_req !== 0 || now.lp_clk_ack) return 0;
        pins.lp_clk_ack = 1;
      end
      LayerErrorClockAcknowledgeDropped: begin
        if (now.pl_clk_req !== 1 || !now.lp_clk_ack) return 0;
        pins.lp_clk_ack = 0;
      end
      LayerErrorRequestWithoutWake: begin
        if (status != StatusReset || now.lp_wake_req || next.lp_wake_req ||
            now.lp_state_req != RequestNop) return 0;
        pins.lp_state_req = RequestLinkReset;
      end
      LayerErrorLinkErrorWithoutWake: begin
        if (status != StatusReset || now.lp_wake_req || next.lp_wake_req)
          return 0;
        pins.lp_linkerror = 1;
      end
      LayerErrorRetimerCredit: pins.lp_retimer_crd = 1;
      LayerErrorUnknownPin: pins.lp_wake_req = 1'bx;

      // Bit stays unknown until the word is accepted, which is only visible
      // in the next clock
      LayerErrorUnknownDataBit: begin
        bit was_accepted = has_unknown_bit && now.lp_valid && now.lp_irdy &&
                        now.pl_trdy === 1 && is_active(status);
        has_unknown_bit = !was_accepted && next.lp_valid && next.lp_irdy;
        if (has_unknown_bit) hide_data_bit();
        return was_accepted;
      end
      LayerErrorPinHighOutOfReset: begin
        if (!in_reset()) return 0;

        // Start of Reset is not announced, so the pin stays asserted until
        // then
        pins.lp_linkerror = 1;
        return 0;
      end
      LayerErrorConfigWithoutClock: begin
        if (now.lp_wake_req || next.lp_wake_req) return 0;

        // Completion needs no credit, so the only missing condition is the
        // clock
        pins.lp_cfg_vld = 1;
        pins.lp_cfg = SidebandOpcodeCompletionWithoutData;
      end
      LayerErrorConfigPhaseMissing: begin
        if (!now.lp_cfg_vld || !next.lp_cfg_vld) return 0;
        pins.lp_cfg_vld = 0;
      end
      LayerErrorConfigCreditSurplus: begin
        if (!own_clock.is_granted() || !next.lp_wake_req) return 0;
        pins.lp_cfg_crd = 1;
      end
      LayerErrorConfigCreditNotReturned: begin
        if (!next.lp_cfg_crd) return 0;
        pins.lp_cfg_crd = 0;
      end
      default:
        `uvm_fatal("item", {"not a fault of the Upper Layer: ", error.name()})
    endcase
    return 1;
  endfunction
endclass
