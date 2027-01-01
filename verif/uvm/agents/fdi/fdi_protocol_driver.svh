// Models the Protocol Layer on FDI. It extends the shared Upper Layer with the
// receiver handshake, the stream ID and the time at which Active is requested.
class fdi_protocol_driver extends layer_upper_driver #(virtual fdi_if);
  `uvm_component_utils(fdi_protocol_driver)

  typedef enum int {
    BringUpRequestAtOnce,

    // Request starts link training. After that the clock may be gated.
    BringUpRequestThenWithdraw,
    BringUpWaitForPresence,
    BringUpWaitForProtocol
  } bring_up_e;

  local bring_up_e bring_up;
  local int unsigned clocks_to_withdraw;
  local bit has_withdrawn;
  protected layer_acknowledger receiver_answer;

  localparam int unsigned WITHDRAW_CLOCKS_MOST = 20;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    receiver_answer = layer_acknowledger::type_id::create("receiver_answer");
    receiver_answer.answer_delay = cfg.acknowledge_delay;
  endfunction

  protected virtual function void restart();
    super.restart();
    receiver_answer.restart();
    choose_bring_up();
  endfunction

  protected virtual function void sample_pins();
    layer_pins_s pins = layer_vif.upper_cb.pins;
    super.sample_pins();
    now.pl_rx_active_req = pins.pl_rx_active_req;
    now.pl_protocol_vld = pins.pl_protocol_vld;
  endfunction

  protected virtual function void drive_control_pins(layer_pins_s pins);
    super.drive_control_pins(pins);
    layer_vif.upper_cb.lp_rx_active_sts <= pins.lp_rx_active_sts;
  endfunction

  protected virtual function void drive_data_pins(layer_pins_s pins);
    super.drive_data_pins(pins);
    layer_vif.upper_transmit_cb.lp_stream <= pins.lp_stream;
    layer_vif.upper_transmit_cb.lp_corrupt_crc <= pins.lp_corrupt_crc;
    layer_vif.upper_transmit_cb.lp_dllp_valid <= pins.lp_dllp_valid;
  endfunction

  // Receiver also has to close in LinkError, so this handshake runs in
  // every state
  protected virtual function void step_engines();
    step_withdrawal();
    super.step_engines();
    receiver_answer.step(now.lp_rx_active_sts
        ? now.pl_rx_active_req || cfg.keeps_receiver_open
        : now.pl_rx_active_req && !cfg.keeps_receiver_shut);
    next.lp_rx_active_sts = receiver_answer.acknowledge;
  endfunction

  // lp_stream has no meaning without valid data, so it gets random values
  protected virtual function void step_data_engines();
    super.step_data_engines();
    next.lp_stream = next.lp_valid ? STREAM_STACK_0_STREAMING : 8'($urandom);
  endfunction

  protected virtual function void start_state();
    if (last_status == StatusReset) choose_bring_up();
  endfunction

  // Link that went down only trains again after a new request
  local function void choose_bring_up();
    if (!std::randomize(bring_up) with {
          may_start_training -> bring_up inside {BringUpRequestAtOnce,
                                                 BringUpRequestThenWithdraw};})
      `uvm_fatal("randomize", "bring_up")
    clocks_to_withdraw = $urandom_range(WITHDRAW_CLOCKS_MOST);
    has_withdrawn = 0;
  endfunction

  // Adapter has sampled the request once the clock handshake has ended. A
  // clock acknowledge from before NOP doesn't count.
  local function void step_withdrawal();
    if (bring_up != BringUpRequestThenWithdraw || has_withdrawn ||
        last_status != StatusReset || !nop_shown ||
        now.lp_state_req != RequestActive ||
        !now.lp_wake_req || now.pl_wake_ack !== 1) return;
    if (clocks_to_withdraw > 0) clocks_to_withdraw--;
    else has_withdrawn = 1;
  endfunction

  protected virtual function bit may_ask_for_active();
    bit is_present = now.pl_inband_pres === 1;
    case (bring_up)
      BringUpRequestAtOnce:       return 1;
      BringUpRequestThenWithdraw: return !has_withdrawn || is_present;
      BringUpWaitForPresence:     return is_present;
      default:                    return is_present && now.pl_protocol_vld === 1;
    endcase
  endfunction

  protected virtual function bit apply_fault(layer_error_e error,
                                             ref layer_pins_s pins);
    case (error)
      LayerErrorReceiverStatusUnrequested: begin
        if (now.pl_rx_active_req !== 0 || now.lp_rx_active_sts) return 0;
        pins.lp_rx_active_sts = 1;
      end
      LayerErrorReceiverStatusDropped: begin
        if (now.pl_rx_active_req !== 1 || !now.lp_rx_active_sts) return 0;
        pins.lp_rx_active_sts = 0;
      end
      LayerErrorWrongStream: begin
        if (!next.lp_valid) return 0;
        pins.lp_stream = ~STREAM_STACK_0_STREAMING;
      end
      LayerErrorUnusedPinHigh: pins.lp_dllp_valid = 1;
      default: begin
        if (!super.apply_fault(error, pins)) return 0;

        // Fault is in the data, so the stream ID stays correct
        if (pins.lp_valid) pins.lp_stream = STREAM_STACK_0_STREAMING;
      end
    endcase
    return 1;
  endfunction
endclass
