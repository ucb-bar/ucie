// Extends the shared Adapter model. With separate data clocks the link only
// comes up after these clocks have run. A stall may start in the clock in which
// the previous acknowledge falls. On request of a test, the last words of the
// remote still arrive in LinkError until the receiver is closed, or the Adapter
// reports a protocol and a format that were never offered.
class protocol_adapter_driver extends fdi_adapter_driver;
  local virtual clock_start_if receive_start_vif;
  local virtual clock_start_if transmit_start_vif;
  local virtual stall_again_if stall_again_vif;
  local protocol_env_config env_cfg;
  local bit stalls_again;
  local bit sends_in_linkerror;
  local bit names_any_protocol;
  local logic [7:0] any_protocol;

  // Level of a failed training has fallen, and its clock request is still
  // pending
  local bit training_has_failed;

  // Phases that no packet of the shared agent can have, sent without a change
  local bit [CONFIG_WIDTH_MAX-1:0] raw_phases[$];

  `uvm_component_utils(protocol_adapter_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Without the interface the driver doesn't wait for a clock
  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual clock_start_if)::get(
            this, "", "awaited_receive_start", receive_start_vif))
      `uvm_info("optional_config", "no receive clock to wait for", UVM_HIGH)
    if (!uvm_config_db #(virtual clock_start_if)::get(
            this, "", "awaited_transmit_start", transmit_start_vif))
      `uvm_info("optional_config", "no transmit clock to wait for", UVM_HIGH)
    if (!uvm_config_db #(virtual stall_again_if)::get(
            this, "", "stall_again_vif", stall_again_vif))
      `uvm_fatal("no_interface", "no interface named stall_again_vif")
    if (!uvm_config_db #(protocol_env_config)::get(
            this, "", "env_cfg", env_cfg))
      `uvm_fatal("no_config", "no settings of the environment")
    if (!uvm_config_db #(bit)::get(
            this, "", "sends_in_linkerror", sends_in_linkerror))
      `uvm_info("optional_config", "sends_in_linkerror not set", UVM_HIGH)
    if (!uvm_config_db #(bit)::get(
            this, "", "names_any_protocol", names_any_protocol))
      `uvm_info("optional_config", "names_any_protocol not set", UVM_HIGH)
  endfunction

  protected virtual function bit may_enter_active();
    return super.may_enter_active() && has_started(receive_start_vif) &&
           (next.pl_state_sts != StatusRetrain || has_clock_back());
  endfunction

  // PHY pauses its transmit clock in Retrain for a new rate or phase. The
  // pause ends before the PHY's link is up again, and therefore before FDI is
  // Active.
  local function bit has_clock_back();
    if (transmit_start_vif == null || transmit_start_vif.rests_anywhere ||
        !transmit_start_vif.is_paused) return 1;
    if (permission.may_enter(StatusActive))
      transmit_start_vif.is_called_back <= 1;
    return 0;
  endfunction

  // Training precedes presence and needs a running transmit clock
  protected virtual function bit may_show_presence();
    return super.may_show_presence() && has_started(transmit_start_vif);
  endfunction

  local function bit has_started(virtual clock_start_if clock_start_vif);
    return clock_start_vif == null || clock_start_vif.is_started;
  endfunction

  // Sends a header without data, regardless of what its opcode announces
  function void send_phase_alone(bit [CONFIG_WIDTH_MAX-1:0] phase);
    raw_phases.push_back(phase);
  endfunction

  function void send_header_alone(bit [HEADER_BITS-1:0] header);
    bit [HEADER_BITS-1:0] left = header;
    repeat (HEADER_BITS / cfg.config_width) begin
      raw_phases.push_back(left & ((64'h1 << cfg.config_width) - 1));
      left >>= cfg.config_width;
    end
  endfunction

  protected virtual function void restart();
    super.restart();
    raw_phases.delete();
    stalls_again = 0;
    training_has_failed = 0;
    stall_again_vif.is_armed <= 0;
    if (transmit_start_vif != null) transmit_start_vif.is_called_back <= 0;
  endfunction

  protected virtual function void step_engines();
    bit was_carrying_on = change == ChangePhaseResuming;
    take_over_stall();
    super.step_engines();
    step_raw_phases();
    if (change == ChangePhaseResuming && !was_carrying_on)
      stalls_again = env_cfg.wants_stall_again();
    stall_again_vif.is_armed <= stalls_again;
  endfunction

  // These phases need the same clock handshake as other packets. The shared
  // agent runs that handshake but doesn't manage these phases, so they wait for
  // its grant here.
  local function void step_raw_phases();
    if (raw_phases.size() == 0 || !config_channel.is_idle()) return;
    if (!own_clock.is_granted()) return;
    next.pl_cfg_vld = 1;
    next.pl_cfg = raw_phases.pop_front();
  endfunction

  // Request rose in the clock in which the acknowledge fell, so the next
  // stall has started
  local function void take_over_stall();
    if (!stalls_again || now.lp_stallack !== 0) return;
    stalls_again = 0;
    next.pl_stallreq = 1;
    change = ChangePhaseWaitingStall;
  endfunction

  protected virtual function void step_own_pins();
    super.step_own_pins();
    if (transmit_start_vif != null && next.pl_state_sts != StatusRetrain)
      transmit_start_vif.is_called_back <= 0;
    step_failed_training();
    if (raw_phases.size() != 0) own_clock.need();
    if (!names_any_protocol || !next.pl_protocol_vld) return;
    if (!now.pl_protocol_vld) any_protocol = $urandom;
    {next.pl_protocol, next.pl_protocol_flitfmt} = any_protocol;
  endfunction

  // Level may fall before the clock is acknowledged. The request stays, so
  // the block still gets its clock.
  local function void step_failed_training();
    if (training_has_failed) begin
      own_clock.need();
      if (own_clock.is_granted()) training_has_failed = 0;
      return;
    end
    if (env_cfg.trainings_to_fail == 0 || link != LinkPhaseIdle ||
        now.pl_state_sts != StatusReset ||
        next.pl_state_sts != StatusReset || own_clock.is_requested()) return;
    own_clock.need();
    if (!own_clock.is_requested()) return;
    next.pl_phyinrecenter = 1;
    training_has_failed = 1;
    env_cfg.trainings_to_fail--;
  endfunction

  // Shared rule closes the receiver based on the state alone once the link
  // is down
  protected virtual function bit is_receiver_open(layer_pins_s pins);
    if (sends_in_linkerror && pins.pl_state_sts == StatusLinkError)
      return pins.pl_rx_active_req && now.pl_rx_active_req &&
             now.lp_rx_active_sts === 1;
    return super.is_receiver_open(pins);
  endfunction

  protected virtual function bit takes_new_flits();
    if (sends_in_linkerror && next.pl_state_sts == StatusLinkError)
      return is_receiver_open(next);
    return super.takes_new_flits();
  endfunction
endclass
