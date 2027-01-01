// Samples both sides of the interface and passes the pins of each clock to all
// checkers
class layer_monitor #(type vif_t = int) extends uvm_monitor;
  `uvm_component_param_utils(layer_monitor #(vif_t))

  layer_config cfg;
  vif_t layer_vif;
  layer_link_status link;

  uvm_analysis_port #(layer_event) event_port;
  uvm_analysis_port #(layer_flit) flit_port;
  uvm_analysis_port #(layer_flit) lone_error_port;

  // Packets of the configuration bus. SidebandDirectionToRemote marks packets
  // of the Upper Layer.
  uvm_analysis_port #(sideband_packet) packet_port;

  // Packets of the local side that the receiver has to drop
  uvm_analysis_port #(sideband_packet) spoiled_port;

  // Checkers of the shared rules, and all other users of the pins
  layer_checker checkers[$];
  protected layer_pin_watcher watchers[$];
  layer_config_checker config_checker;
  layer_reset_checker reset_checker;
  sideband_packet_checker packet_checker;

  protected layer_pins_s past;
  local realtime past_time;
  local bit was_in_reset = 1;
  local layer_packet_assembler assemblers[layer_role_e];
  local realtime packet_start[layer_role_e];
  local int unsigned handshake_clocks[layer_event_e];
  local byte unsigned downward_bytes[$];
  local byte unsigned upward_bytes[$];

  // Updated with the data clock, so that a single clock of pl_trdy is not
  // missed. Set from a stall in Active until pl_trdy or a change of state.
  local bit was_stalled;
  local bit ready_during_stall;

  // Acknowledge too short for a slow data clock, and a visit to another
  // state that is over before its next edge
  local bit acknowledge_seen;
  local bit has_left_active;

  local bit word_offer_reported;
  local bit word_was_offered;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_port = new("event_port", this);
    flit_port = new("flit_port", this);
    lone_error_port = new("lone_error_port", this);
    packet_port = new("packet_port", this);
    spoiled_port = new("spoiled_port", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(vif_t)::get(this, "", "vif", layer_vif))
      `uvm_fatal("no_interface", "no interface named vif")
    build_assembler(LayerRoleUpper);
    build_assembler(LayerRoleLower);
    if (cfg.has_checks) build_checkers();
  endfunction

  local function void build_assembler(layer_role_e sender);
    assemblers[sender] = layer_packet_assembler::type_id::create(
        $sformatf("assemblers[%0d]", sender));
    assemblers[sender].width = cfg.config_width;
    if (sender == cfg.role) assemblers[sender].link = link;
  endfunction

  protected virtual function void build_checkers();
    layer_data_checker data_checker =
        layer_data_checker::type_id::create("data_checker", this);
    data_checker.link = link;
    config_checker =
        layer_config_checker::type_id::create("config_checker", this);
    config_checker.link = link;
    reset_checker = layer_reset_checker::type_id::create("reset_checker", this);
    packet_checker =
        sideband_packet_checker::type_id::create("packet_checker", this);
    checkers = '{
      reset_checker,
      config_checker,
      layer_state_checker::type_id::create("state_checker", this),
      layer_stall_checker::type_id::create("stall_checker", this),
      layer_clock_checker::type_id::create("clock_checker", this),
      data_checker
    };
    foreach (checkers[i]) begin
      checkers[i].cfg = cfg;
      checkers[i].interface_prefix =
          cfg.config_location == SidebandLocationRdi ? "rdi" : "fdi";
      watchers.push_back(checkers[i]);
    end
  endfunction

  // For a testbench that compares these pins with another interface
  function void add_watcher(layer_pin_watcher watcher);
    watchers.push_back(watcher);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      watch_control();
      if (cfg.has_separate_clocks) watch_transmit();
      if (cfg.has_separate_clocks) watch_receive();
    join
  endtask

  local task watch_control();
    forever begin
      layer_pins_s now;
      @(layer_vif.monitor_cb);
      now = layer_vif.monitor_cb.pins;
      if (layer_vif.monitor_cb.reset !== 0) begin
        if (!was_in_reset) enter_reset(now);
      end else if (was_in_reset) leave_reset(now);
      else watch_clock(now);
      past = now;
      past_time = $realtime;
    end
  endtask

  // First edge after reset still shows the reset values of the pins. With a
  // stopped clock, that edge may already carry the first word. A reset may also
  // pass without an edge, and the pins of the old link don't count then.
  local task watch_transmit();
    layer_pins_s earlier;
    forever begin
      layer_pins_s now;
      @(layer_vif.monitor_transmit_cb);
      now = layer_vif.monitor_transmit_cb.pins;
      if (layer_vif.monitor_transmit_cb.down_is_cleared) earlier = '0;
      if (layer_vif.monitor_transmit_cb.down_is_cleared &&
          layer_vif.monitor_transmit_cb.reset === 0 && cfg.has_checks)
        reset_checker.check_transmit_reset_exit(
            now, layer_vif.monitor_transmit_cb.lp_data);
      if (!was_in_reset && layer_vif.monitor_transmit_cb.reset === 0)
        judge_transmit(earlier, now, layer_vif.monitor_transmit_cb.lp_data);
      earlier = was_in_reset ? '0 : now;
    end
  endtask

  local task watch_receive();
    layer_pins_s earlier;
    forever begin
      layer_pins_s now;
      @(layer_vif.monitor_receive_cb);
      now = layer_vif.monitor_receive_cb.pins;
      if (layer_vif.monitor_receive_cb.up_is_cleared) earlier = '0;
      if (layer_vif.monitor_receive_cb.up_is_cleared &&
          layer_vif.monitor_receive_cb.reset === 0 && cfg.has_checks)
        reset_checker.check_receive_reset_exit(
            now, layer_vif.monitor_receive_cb.pl_data);
      if (!was_in_reset && layer_vif.monitor_receive_cb.reset === 0)
        judge_receive(earlier, now, layer_vif.monitor_receive_cb.pl_data);
      earlier = was_in_reset ? '0 : now;
    end
  endtask

  local function void enter_reset(layer_pins_s now);
    was_in_reset = 1;
    link.in_reset = 1;
    publish_event(LayerEventResetStarted, now);
  endfunction

  local function void leave_reset(layer_pins_s now);
    was_in_reset = 0;
    past = '0;
    if (cfg.has_checks) begin
      foreach (watchers[i]) watchers[i].restart();
      reset_checker.check_reset_exit(now, layer_vif.monitor_cb.lp_data,
                                     layer_vif.monitor_cb.pl_data);
    end
    foreach (assemblers[i]) assemblers[i].restart();
    handshake_clocks.delete();
    downward_bytes.delete();
    upward_bytes.delete();
    was_stalled = 0;
    word_offer_reported = 0;
    note_link(now);
    publish_event(LayerEventResetEnded, now);
    link.in_reset = 0;
    link.has_run = 1;
  endfunction

  local function void note_link(layer_pins_s now);
    if (link.asks_for_stall && now.pl_stallreq !== 1)
      link.stall_released_at = $realtime;
    if (!link.asks_for_stall && now.pl_stallreq === 1)
      link.stall_asked_at = $realtime;
    link.asks_for_stall = now.pl_stallreq === 1;
    link.is_leaving = now.pl_state_sts === StatusActive &&
                      (link.is_leaving || now.pl_stallreq === 1 &&
                                          now.lp_stallack === 1);
    link.has_stall_ended = link.is_leaving && now.pl_stallreq === 0 &&
                           now.lp_stallack === 0;
    if (link.status !== now.pl_state_sts) link.status_since = $realtime;
    link.status = now.pl_state_sts;
    link.request = now.lp_state_req;
    link.is_present = now.pl_inband_pres;
    link.is_training = now.pl_phyinrecenter;
    link.asks_linkerror = now.lp_linkerror;
    link.shows_training_error = now.pl_trainerror;
    link.wants_receiver = now.pl_rx_active_req === 1;
    link.speed = speed_of(now);
  endfunction

  local function void watch_clock(layer_pins_s now);
    foreach (watchers[i]) watchers[i].check_clock(past, now);
    collect_config(LayerRoleUpper, now.lp_cfg_vld, now.lp_cfg);
    collect_config(LayerRoleLower, now.pl_cfg_vld, now.pl_cfg);
    if (!cfg.has_separate_clocks) begin
      judge_transmit(past, now, layer_vif.monitor_cb.lp_data);
      judge_receive(past, now, layer_vif.monitor_cb.pl_data);
    end
    if (cfg.has_separate_clocks) begin
      if (!is_active(now.pl_state_sts)) begin
        has_left_active = 1;
        acknowledge_seen = 0;
      end else acknowledge_seen |= now.lp_stallack === 1;
    end
    find_events(now);
    note_link(now);
  endfunction

  local function void collect_config(layer_role_e sender, logic valid,
                                     logic [CONFIG_WIDTH_MAX-1:0] phase);
    bit [63:0] header, data;
    sideband_packet packet;
    if (cfg.has_checks)
      if (assemblers[sender].is_inside_packet())
        config_checker.check_phase_gap(sender, valid);
      else if (valid) config_checker.check_first_phase(sender, phase[4:0]);
    if (valid !== 1) return;
    if (!assemblers[sender].is_inside_packet())
      packet_start[sender] = $realtime;
    if (!assemblers[sender].add_phase(phase, header, data)) return;
    packet = sideband_packet::type_id::create("packet");
    packet.location = cfg.config_location;
    packet.direction = sender == LayerRoleUpper ? SidebandDirectionToRemote
                                                : SidebandDirectionFromRemote;
    packet.unpack_bits(header, data);
    packet.start_time = packet_start[sender];
    if (cfg.sends_spoiled_packets && sender == cfg.role && is_spoiled(packet))
    begin
      packet.had_data_phases = assemblers[sender].had_data_phases();

      // Header with a correct parity and an unknown opcode counts as one
      // packet of any length, unless the opcode is listed as one without data
      packet.has_leftover = assemblers[sender].has_leftover() &&
                            (sideband_packet::is_header_spoiled(header) ||
                             packet.opcode == SidebandOpcodeManagementWithoutData);
      if (cfg.has_checks && packet.has_leftover)
        config_checker.allow_credit(sender);
      `uvm_info("spoiled", packet.convert2string(), UVM_HIGH)
      spoiled_port.write(packet);
      return;
    end
    if (!cfg.checks_reserved_fields || sender == cfg.role &&
        (cfg.sends_reserved_bits || cfg.sends_broken_requests))
      packet.drop_reserved_bits();
    if (cfg.has_checks && !(cfg.sends_broken_requests && sender == cfg.role &&
                            packet.is_broken_request())) begin
      packet_checker.allows_any_destination = cfg.sends_any_destination &&
                                              sender == cfg.role;
      void'(packet_checker.check_packet(packet));
    end
    packet_port.write(packet);
  endfunction

  local function bit is_spoiled(sideband_packet packet);
    return packet.has_bad_parity() || packet.is_unknown_packet() ||
           is_message(packet.opcode) && packet.has_undefined_destination() ||
           packet.has_undefined_sender() || packet.is_misplaced() ||
           packet.is_answer_of_nobody() ||
           packet.is_undefined_message() || packet.is_unused_message();
  endfunction

  // Remaining beats of a Flit never arrive after the link went down
  local function void judge_transmit(layer_pins_s earlier, layer_pins_s now,
                                     logic [DATA_BITS_MAX-1:0] lp_data);
    foreach (watchers[i]) watchers[i].check_transmit_clock(earlier, now);
    follow_stall(now);
    follow_offers(earlier, now);
    if (!is_active(now.pl_state_sts)) downward_bytes.delete();
    else if (now.lp_valid && now.lp_irdy && now.pl_trdy)
      collect_beat(LayerDirectionDownward, downward_bytes, lp_data, now.pl_state_sts);
  endfunction

  // After pl_stallreq has fallen, pl_trdy shows that the state doesn't change.
  // This holds even if pl_trdy falls before lp_stallack.
  local function void follow_stall(layer_pins_s now);
    if (has_left_active) was_stalled = 0;
    has_left_active = 0;
    if (acknowledge_seen && !was_stalled) begin
      word_was_offered = 0;
      ready_during_stall = 0;
      was_stalled = 1;
    end
    acknowledge_seen = 0;
    if (now.pl_state_sts !== StatusActive) was_stalled = 0;
    else if (now.lp_stallack === 1) begin
      if (!was_stalled) word_was_offered = 0;
      was_stalled = 1;
      if (now.pl_stallreq !== 0) ready_during_stall = 0;
      else if (now.pl_trdy === 1) ready_during_stall = 1;
    end else if (was_stalled && (now.pl_trdy === 1 || ready_during_stall)) begin
      was_stalled = 0;
      link.is_leaving = 0;
      link.has_stall_ended = 0;
      publish_event(LayerEventLinkResumed, now);
    end else if (was_stalled && now.lp_valid === 1 && !word_was_offered) begin
      word_was_offered = 1;
      publish_event(LayerEventWordOfferedInGap, now);
    end
  endfunction

  local function void follow_offers(layer_pins_s earlier, layer_pins_s now);
    if (now.pl_state_sts !== earlier.pl_state_sts ||
        !is_active(now.pl_state_sts) && now.lp_valid !== 1) word_offer_reported = 0;
    if (now.lp_valid !== 1 || word_offer_reported) return;
    word_offer_reported = 1;
    publish_event(LayerEventWordOffered, now);
  endfunction

  // Upper Layer drops a Flit with an error
  local function void judge_receive(layer_pins_s earlier, layer_pins_s now,
                                    logic [DATA_BITS_MAX-1:0] pl_data);

    // LinkError has no handshake before it, so data on a separate clock stops
    // later than the state changes
    bit is_open = is_receiver_open(now) || cfg.has_separate_clocks &&
                  now.pl_state_sts == StatusLinkError;
    foreach (watchers[i]) watchers[i].check_receive_clock(earlier, now);
    if (!is_open || now.pl_error) upward_bytes.delete();

    // Remaining beats of a longer Flit are lost, so an error can only mark
    // a Flit of one beat
    if (is_open && now.pl_valid &&
        (!now.pl_error || cfg.flit_beats == 1))
      collect_beat(LayerDirectionUpward, upward_bytes, pl_data, now.pl_state_sts,
                   now.pl_error);
    else if (is_open && now.pl_error) collect_lone_error(now.pl_state_sts);
  endfunction

  local function void collect_lone_error(logic [3:0] status);
    layer_flit flit = layer_flit::type_id::create("flit");
    flit.direction = LayerDirectionUpward;
    flit.status = status;
    flit.has_error = 1;
    flit.is_error_alone = 1;
    lone_error_port.write(flit);
  endfunction

  protected virtual function bit is_receiver_open(layer_pins_s now);
    return is_active(now.pl_state_sts);
  endfunction

  local function void collect_beat(layer_direction_e direction,
                                   ref byte unsigned bytes[$],
                                   input logic [DATA_BITS_MAX-1:0] data,
                                   input logic [3:0] status,
                                   input bit has_error = 0);
    layer_flit flit;
    if (cfg.has_checks) reset_checker.check_beat(direction, data);
    for (int unsigned i = 0; i < cfg.data_bytes; i++)
      bytes.push_back(data[BITS_PER_BYTE*i+:BITS_PER_BYTE]);
    if (bytes.size() != cfg.flit_bytes()) return;
    flit = layer_flit::type_id::create("flit");
    flit.direction = direction;
    flit.data = bytes;
    flit.status = status;
    flit.has_error = has_error;
    bytes.delete();
    flit_port.write(flit);
  endfunction

  protected virtual function void find_events(layer_pins_s now);
    if (now.pl_state_sts !== past.pl_state_sts)
      publish_event(LayerEventStatusChanged, now);
    if (now.lp_state_req !== past.lp_state_req)
      publish_event(LayerEventRequestChanged, now);
    if (now.lp_linkerror && !past.lp_linkerror)
      publish_event(LayerEventLinkErrorRaised, now);
    if (now.pl_inband_pres !== past.pl_inband_pres)
      publish_event(LayerEventPresenceChanged, now);
    if (now.pl_phyinrecenter !== past.pl_phyinrecenter)
      publish_event(LayerEventTrainingChanged, now);
    if (now.pl_max_speedmode !== past.pl_max_speedmode)
      publish_event(LayerEventSpeedLimitChanged, now);
    if (now.pl_error && !past.pl_error || now.pl_cerror || now.pl_nferror ||
        now.pl_trainerror && !past.pl_trainerror)
      publish_event(LayerEventErrorReported, now);
    time_handshake(LayerEventStallAcknowledged, now.pl_stallreq, now.lp_stallack,
                   past.lp_stallack, now);
    time_handshake(LayerEventWakeAcknowledged, now.lp_wake_req, now.pl_wake_ack,
                   past.pl_wake_ack, now);
    time_handshake(LayerEventClockAcknowledged, now.pl_clk_req, now.lp_clk_ack,
                   past.lp_clk_ack, now);
    if (past.lp_clk_ack && !now.lp_clk_ack)
      publish_event(LayerEventClockReleased, now);
    if (past.lp_stallack && !now.lp_stallack)
      publish_event(LayerEventStallFinished, now);
  endfunction

  protected function void time_handshake(layer_event_e kind, logic request,
                                     logic acknowledge, logic was_acknowledged,
                                     layer_pins_s now);
    link.note_handshake(kind, request, acknowledge);
    if (acknowledge && !was_acknowledged) begin
      publish_event(kind, now, handshake_clocks[kind]);
      handshake_clocks[kind] = 0;
    end else if (request && !acknowledge) handshake_clocks[kind]++;
  endfunction

  protected function void publish_event(layer_event_e kind, layer_pins_s now,
                                    int unsigned clocks = 0);
    layer_event item = layer_event::type_id::create("item");
    item.kind = kind;
    item.past = past;
    item.now = now;
    item.past_time = past_time;
    item.clocks = clocks;
    `uvm_info("event", item.convert2string(), UVM_HIGH)
    event_port.write(item);
  endfunction
endclass
