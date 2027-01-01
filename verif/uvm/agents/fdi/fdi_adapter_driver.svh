// Models the Adapter on FDI. It extends the shared Lower Layer with the
// receiver handshake and the negotiated protocol.
class fdi_adapter_driver extends layer_lower_driver #(virtual fdi_if);
  `uvm_component_utils(fdi_adapter_driver)

  // Orders that the spec leaves open to the Adapter, drawn once for each state
  typedef struct packed {
    // Receiver opens before the Protocol Layer requests Active, as if the
    // remote Link partner had requested it
    bit opens_early;

    // Receiver closes before the stall handshake instead of after it
    bit shuts_before_stall;

    // pl_phyinrecenter is asserted before pl_state_sts leaves Active
    bit recenters_first;
  } habits_s;

  local habits_s habits;

  // Set by a testbench that connects a real Adapter's RDI. They show that the
  // RDI link is training, or that this driver has not followed that training
  // yet.
  bit link_trains;

  // With this bit set, pl_phyinrecenter is asserted in Active only while the
  // PHY trains, as FDI can take long to follow into Retrain
  bit follows_link_training;

  local int unsigned receiver_wait_cycles;

  // Set from an edge of pl_rx_active_req to the next clock handshake
  local bit edge_needs_clock;
  local layer_seq_item reopen_items[$];

  local bit reopens_at_once;
  local bit opens_at_once;
  local bit has_opened_at_once;
  local logic [3:0] last_status;

  // `pl_protocol` may change only after the link has been down. It must have
  // been valid in the clock before that, so a value that becomes valid as the
  // link goes down is kept.
  local bit protocol_may_end;
  local bit protocol_was_shown;

  localparam int unsigned PROTOCOL_CHANCE_EARLY = 64;
  localparam int unsigned PROTOCOL_CHANCE = 8;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void restart();
    super.restart();
    abandon_items(reopen_items);
    last_status = StatusReset;
    protocol_may_end = 0;
    protocol_was_shown = 0;
    edge_needs_clock = 0;
    opens_at_once = 0;
    has_opened_at_once = 0;
    start_state();
  endfunction

  local function void start_state();
    habits = habits_s'($urandom);
    receiver_wait_cycles = cfg.transition_delay.draw();
  endfunction

  protected virtual function void accept_state_item(layer_seq_item item);
    if (item.operation == LayerOperationReopenReceiver) begin
      reopen_items.push_back(item);
      reopens_at_once = happens(cfg.reopens_at_once_percent);
    end else super.accept_state_item(item);
  endfunction

  protected virtual function void sample_pins();
    layer_pins_s pins = layer_vif.lower_cb.pins;
    super.sample_pins();
    now.lp_rx_active_sts = pins.lp_rx_active_sts;
    has_opened_at_once = opens_at_once && !next.pl_rx_active_req &&
                         now.lp_rx_active_sts === 0;
    if (!has_opened_at_once) return;
    now.pl_rx_active_req = 1;
    next.pl_rx_active_req = 1;
  endfunction

  protected virtual function void sample_receive_pins(layer_pins_s pins);
    super.sample_receive_pins(pins);
    now.pl_rx_active_req = pins.pl_rx_active_req;
    now.lp_rx_active_sts = pins.lp_rx_active_sts;
  endfunction

  protected virtual function void drive_control_pins(layer_pins_s pins);
    super.drive_control_pins(pins);
    layer_vif.lower_cb.pl_rx_active_req <= pins.pl_rx_active_req;
    layer_vif.lower_cb.receiver_opens_at_once <= opens_at_once;
    layer_vif.lower_cb.pl_protocol <= pins.pl_protocol;
    layer_vif.lower_cb.pl_protocol_flitfmt <= pins.pl_protocol_flitfmt;
    layer_vif.lower_cb.pl_protocol_vld <= pins.pl_protocol_vld;
    layer_vif.lower_cb.pl_phyinl1 <= pins.pl_phyinl1;
    layer_vif.lower_cb.pl_phyinl2 <= pins.pl_phyinl2;
  endfunction

  protected virtual function void drive_receive_pins(layer_pins_s pins);
    super.drive_receive_pins(pins);
    layer_vif.lower_receive_cb.pl_stream <= pins.pl_stream;
    layer_vif.lower_receive_cb.pl_dllp_valid <= pins.pl_dllp_valid;
    layer_vif.lower_receive_cb.pl_flit_cancel <= pins.pl_flit_cancel;
  endfunction

  // pl_stream has no meaning without valid data, so it gets random values
  protected virtual function void step_data();
    super.step_data();
    next.pl_stream = next.pl_valid ? STREAM_STACK_0_STREAMING : 8'($urandom);
  endfunction

  protected virtual function void step_own_pins();
    if (next.pl_state_sts != last_status) begin
      last_status = next.pl_state_sts;
      if (last_status inside {StatusReset, StatusLinkError})
        protocol_may_end = protocol_was_shown;
      start_state();
    end
    step_protocol();
    step_recenter();
    step_receiver();
  endfunction

  local function void step_protocol();
    protocol_was_shown = next.pl_protocol_vld;
    if (next.pl_protocol_vld) begin
      if (protocol_may_end && link == LinkPhaseIdle && has_chance(PROTOCOL_CHANCE))
        next.pl_protocol_vld = 0;
    end else if (last_status == StatusReset &&
                 (link == LinkPhasePresent && has_chance(PROTOCOL_CHANCE) ||
                  link == LinkPhaseTraining && has_chance(PROTOCOL_CHANCE_EARLY)))
    begin
      next.pl_protocol_vld = 1;
      protocol_may_end = 0;
    end
    {next.pl_protocol, next.pl_protocol_flitfmt} =
        next.pl_protocol_vld ? {PROTOCOL_STREAMING, FORMAT_RAW} : 8'($urandom);
  endfunction

  local function bit has_chance(int unsigned clocks);
    return $urandom_range(clocks - 1) == 0;
  endfunction

  // "It must de-assert during" those states, which includes their first clock
  protected virtual function void follow_state();
    drop_presence(next);
  endfunction

  local function void drop_presence(ref layer_pins_s pins);
    if (is_link_down(pins.pl_state_sts) && pins.pl_state_sts != StatusReset)
      pins.pl_inband_pres = 0;
  endfunction

  // pl_inband_pres is a level that stays asserted, so it may rise before the
  // clock handshake
  protected virtual function bit may_show_presence();
    return own_clock.is_granted() || $urandom_range(1);
  endfunction

  protected virtual function bit may_recenter_unasked();
    return 1;
  endfunction

  // Shared driver models the PHY's own pin, which is asserted for only a
  // part of this time
  local function void step_recenter();
    if (is_active(last_status))
      next.pl_phyinrecenter = !follows_link_training &&
                              target == StatusRetrain &&
                              now.lp_state_req !== RequestRetrain &&
                              habits.recenters_first;
    else if (last_status == StatusRetrain) next.pl_phyinrecenter = 1;
    else if (link == LinkPhasePresent) next.pl_phyinrecenter = 1;
    if (!link_trains) return;
    next.pl_phyinrecenter = 1;
    own_clock.need();
  endfunction

  local function void step_receiver();
    bit wants_open = should_be_open();
    next.lp_rx_active_sts = now.lp_rx_active_sts;
    if (reopen_items.size() != 0) step_reopen();

    // Request has to last one clock longer than its use, or the pin would
    // fall in between
    opens_at_once = has_opened_at_once || may_open_at_once();

    // Protocol Layer's clock may be gated, so the clock request is needed
    // to sample the level
    if (next.pl_rx_active_req !== now.lp_rx_active_sts) begin
      own_clock.need();
      return;
    end
    if (own_clock.is_granted()) edge_needs_clock = 0;
    if (next.pl_rx_active_req == wants_open) return;

    // lp_rx_active_sts may change before the clock handshake has ended
    if (edge_needs_clock) begin
      own_clock.need();
      return;
    end
    if (!wants_open && !is_silent()) return;
    if (receiver_wait_cycles > 0) begin
      receiver_wait_cycles--;
      return;
    end
    own_clock.need();
    if (!own_clock.is_requested()) return;
    next.pl_rx_active_req = wants_open;
    edge_needs_clock = 1;
    receiver_wait_cycles = cfg.transition_delay.draw();
  endfunction

  local function bit may_open_at_once();
    return reopens_at_once && reopen_items.size() != 0 &&
           !next.pl_rx_active_req && now.lp_rx_active_sts &&
           is_active(last_status) && !is_leaving();
  endfunction

  // True if no Flit is incomplete and no data is on the pins. After a framing
  // error the remaining Flits wait for Retrain.
  local function bit is_silent();
    if (cfg.loses_no_data && data_items.size() != 0 && !error_pending &&
        is_receiver_active(now)) return 0;
    return flit == null && !next.pl_valid && !next.pl_error;
  endfunction

  local function bit is_leaving();
    return target != last_status && !is_active(target);
  endfunction

  local function bit should_be_open();
    case (last_status)
      StatusReset: begin
        if (is_leaving()) return may_stay_open();
        return link == LinkPhasePresent && (habits.opens_early || active_after_nop);
      end
      StatusRetrain: begin
        if (is_leaving()) return may_stay_open();
        return recenter_wait == 0;
      end
      StatusActive, StatusActivePmnak: begin
        if (is_leaving())
          return !habits.shuts_before_stall &&
                 !(change inside {ChangePhaseStalled, ChangePhaseReleasedEarly});
        return reopen_items.size() == 0;
      end
      default: return 0;
    endcase
  endfunction

  // Only LinkError may be entered with the receiver open
  local function bit may_stay_open();
    return target == StatusLinkError && next.pl_rx_active_req;
  endfunction

  local function void step_reopen();
    if (is_active(last_status) && !is_leaving() && !is_receiver_shut(now) &&
        !has_opened_at_once) return;
    reopen_items[0].finish(last_status, !is_active(last_status));
    void'(reopen_items.pop_front());
  endfunction

  protected virtual function bit is_receiver_open(layer_pins_s pins);
    return is_receiver_active(pins);
  endfunction

  protected virtual function bit takes_new_flits();
    if (cfg.loses_no_data) return is_receiver_active(next);
    return is_receiver_active(next) && !is_leaving() && should_be_open();
  endfunction

  // Remote may send data as soon as both sides are in Active, so the
  // receiver has to be ready before. pl_protocol was already shown in Reset by
  // then.
  protected virtual function bit may_enter_active();
    return is_receiver_active(now) && is_receiver_active(next) &&
           now.pl_protocol_vld;
  endfunction

  protected virtual function bit may_leave_for(logic [3:0] status);
    if (is_active(status)) return 1;
    return is_silent() && is_receiver_shut(now) && !next.pl_rx_active_req;
  endfunction

  protected virtual function bit apply_fault(layer_error_e error,
                                             ref layer_pins_s pins);
    logic [3:0] status = now.pl_state_sts;
    bit is_confirmed = now.pl_clk_req && now.lp_clk_ack === 1;
    case (error)
      LayerErrorReceiverRequestDropped: begin
        if (!now.pl_rx_active_req || now.lp_rx_active_sts !== 0) return 0;
        pins.pl_rx_active_req = 0;
      end
      LayerErrorReceiverRequestTooEarly: begin
        if (now.pl_rx_active_req || now.lp_rx_active_sts !== 1 ||
            !may_open_receiver(next.pl_state_sts)) return 0;
        pins.pl_rx_active_req = 1;
      end
      LayerErrorReceiverOpenedWhenDown: begin
        if (!(status inside {StatusLinkReset, StatusDisabled}) ||
            status != next.pl_state_sts || !is_receiver_shut(now)) return 0;
        pins.pl_rx_active_req = 1;
      end
      LayerErrorReceiverWithoutClock: begin
        if (status != StatusReset || now.pl_clk_req || next.pl_clk_req ||
            !is_receiver_shut(now)) return 0;
        pins.pl_rx_active_req = 1;
      end
      LayerErrorActiveWithClosedReceiver: begin
        if (status != StatusReset || !active_after_nop || !is_confirmed ||
            !now.pl_inband_pres || !now.pl_protocol_vld ||
            is_receiver_active(now)) return 0;
        pins.pl_state_sts = StatusActive;
      end
      LayerErrorActiveLeftWithOpenReceiver: begin
        if (!is_active(status) || change != ChangePhaseStalled || !is_leaving() ||
            target == StatusLinkError || !is_receiver_active(now)) return 0;
        pins.pl_state_sts = target;
        drop_presence(pins);
        pins.pl_trdy = 0;
        pins.pl_valid = 0;
        pins.pl_error = 0;
      end
      LayerErrorDownWithOpenReceiver: begin
        if (!(status inside {StatusReset, StatusRetrain}) ||
            !(target inside {StatusLinkReset, StatusDisabled}) ||
            now.pl_stallreq || now.lp_stallack ||
            !is_confirmed || !is_receiver_active(now)) return 0;
        pins.pl_state_sts = target;
        drop_presence(pins);
        pins.pl_valid = 0;
        pins.pl_error = 0;
      end
      LayerErrorLinkErrorLeftWithOpenReceiver: begin
        // Pending stall handshake would violate another rule
        if (status != StatusLinkError || now.lp_linkerror !== 0 ||
            now.pl_stallreq || now.lp_stallack !== 0 ||
            now.pl_trdy || !is_confirmed || is_receiver_shut(now)) return 0;
        pins.pl_state_sts = StatusReset;
      end
      LayerErrorValidToClosedReceiver: begin
        if (next.pl_rx_active_req) return 0;
        pins.pl_valid = 1;
        pins.pl_stream = STREAM_STACK_0_STREAMING;
      end
      LayerErrorPlErrorToClosedReceiver: begin
        if (next.pl_rx_active_req) return 0;
        pins.pl_error = 1;
      end
      LayerErrorActiveWithoutProtocol: begin
        if (status != StatusReset || !active_after_nop || !is_confirmed ||
            !now.pl_inband_pres || now.pl_protocol_vld ||
            next.pl_protocol_vld || !is_receiver_active(now)) return 0;
        pins.pl_state_sts = StatusActive;
      end
      LayerErrorProtocolValidDropped: begin
        if (!is_active(status) || protocol_may_end) return 0;
        pins.pl_protocol_vld = 0;
      end
      LayerErrorWrongProtocol: begin
        if (next.pl_state_sts != StatusReset || !next.pl_inband_pres ||
            !next.pl_protocol_vld) return 0;
        pins.pl_protocol = 0;
      end
      LayerErrorTrainingHidden: begin
        if (status != StatusRetrain || next.pl_state_sts != StatusRetrain)
          return 0;
        pins.pl_phyinrecenter = 0;
      end
      LayerErrorWrongStream: begin
        if (!next.pl_valid) return 0;
        pins.pl_stream = ~STREAM_STACK_0_STREAMING;
      end
      LayerErrorUnusedPinHigh: pins.pl_flit_cancel = 1;
      default: begin
        if (!super.apply_fault(error, pins)) return 0;

        // pl_inband_pres has to match the state that the fault shows, not the
        // state that it hides
        if (status == StatusRetrain && is_link_down(next.pl_state_sts))
          pins.pl_inband_pres = now.pl_inband_pres;
        if (error != LayerErrorPresenceHeldWhenDown) drop_presence(pins);

        // Fault is in the data, so the stream ID stays correct
        if (pins.pl_valid) pins.pl_stream = STREAM_STACK_0_STREAMING;
      end
    endcase
    return 1;
  endfunction
endclass
