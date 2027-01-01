// Adapter built from the drivers of the agents, to test the environment. It
// isn't a reference for the design. The Adapter on FDI, the Adapter on RDI and
// the state machine for the messages come from the agents
class adapter_model extends uvm_component;
  fdi_agent fdi;
  rdi_agent rdi;
  layer_packet_agent bus;

  // Responds to the register accesses of the Protocol Layer
  layer_packet_agent protocol_bus;
  virtual adapter_register_if adapter_register_vif;

  uvm_analysis_imp_fdi #(layer_event, adapter_model) fdi_imp;
  uvm_analysis_imp_message #(sideband_packet, adapter_model) message_imp;
  uvm_analysis_port #(sideband_packet) message_port;
  uvm_analysis_imp_fdi_word #(layer_flit, adapter_model) fdi_word_imp;
  uvm_analysis_imp_rdi_word #(layer_flit, adapter_model) rdi_word_imp;

  adapter_design_s built;

  // Timeouts of this run, in percent of the shortest ones allowed
  protected int unsigned exchange_percent;
  protected int unsigned handshake_percent;
  bit has_separate_clocks;

  // Clocks that the checkers allow for a decision to cross the design
  int unsigned crossing_clocks;

  `uvm_component_utils(adapter_model)

  protected sideband_config bus_cfg;
  protected adapter_model_partner own;
  protected sideband_remote_sequence speaker;
  protected sideband_remote_sequence protocol_speaker;
  protected adapter_forward_sequence down;
  protected adapter_forward_sequence up;

  protected logic [3:0] rdi_status;
  protected logic [3:0] fdi_status;
  local realtime link_down_until;

  // Register accesses may use the link from the start of its training
  protected bit has_link;
  local realtime link_since;
  local int unsigned rdi_clocks;
  local bit [3:0] states_since_rdi;
  local bit [3:0] states_since_fdi;

  // Depth that RDI reached and that FDI still has to follow. RDI may
  // already have left it
  protected link_depth_e fdi_owes;

  // State that RDI entered while FDI was still in an earlier LinkError. FDI
  // has to enter it after it leaves LinkError
  local logic [3:0] missed_exit;

  // Whether the Protocol Layer has requested Active in the present LinkError of
  // RDI
  local bit linkerror_exit_asked;

  // Conditions for RDI to leave Reset. Either a link was present in this
  // Reset, or the Protocol Layer has changed its request from NOP to Active
  // since RDI was last up
  local bit link_was_shown;
  local bit start_is_wanted;
  local logic [3:0] past_fdi_request;

  // Whether the Protocol Layer has requested Active after NOP in the present
  // state
  local bit nop_seen;
  protected bit is_asked;
  protected bit is_present;
  protected bit receiver_is_open;
  local receiver_opening opening;
  local bit went_down;
  protected bit link_error_asked;
  local bit retrain_asked;
  protected bit exit_commanded;
  protected bit exit_requested;

  // LinkReset or Disabled that the Protocol Layer or the remote requested
  // stays pending until FDI has entered that state or a deeper one. This also
  // holds if RDI goes down or a training fails before both dies agree.
  // LinkReset doesn't satisfy a request for Disabled
  local bit owed_exits[link_depth_e];
  local link_depth_e owed_exit_commanded;

  // Remote still has to receive this request
  local bit asks_for_disabled;

  // Deepest state of FDI since RDI last went down
  local link_depth_e depth_since_down;
  local bit retrain_was_set;
  local bit rdi_was_stalled;
  local bit remote_agreed;
  local int unsigned exit_clocks;
  local bit is_stalling_fdi;
  local bit was_behind;
  local int unsigned usual_valid_percent;
  local random_delay usual_gap;
  local state_request_e rdi_goal;

  protected int unsigned exchange_clocks;
  protected int unsigned waited[sideband_msg_e];
  protected bit waits_for_remote;
  local bit active_is_old;
  local bit remote_asked;
  protected bit gave_up;

  // Messages of this clock. The state of RDI in this clock has to be evaluated
  // first
  protected sideband_packet arrivals[$];
  local realtime arrival_times[$];

  // Remote may enter Active first and request an exit while the link still
  // trains here. The response waits for RDI, as in the design. It is still due
  // within 8 ms of the request, and a longer training violates this limit
  local sideband_packet early_requests[$];

  protected adapter_reports_s reports;

  localparam int unsigned LATE_PERCENT_MOST = 140;
  localparam int unsigned PM_ANSWER_MARGIN = 100;
  localparam int unsigned ENTRY_CLOCKS = 3;
  localparam int unsigned WORDS_BEHIND_MOST = 4;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    fdi_imp = new("fdi_imp", this);
    message_imp = new("message_imp", this);
    message_port = new("message_port", this);
    fdi_word_imp = new("fdi_word_imp", this);
    rdi_word_imp = new("rdi_word_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    sideband_config protocol_cfg =
        sideband_config::type_id::create("protocol_cfg");
    fdi_config fdi_cfg = fdi_config::type_id::create("fdi_cfg");
    rdi_config rdi_cfg = rdi_config::type_id::create("rdi_cfg");
    super.build_phase(phase);
    if (!uvm_config_db #(virtual adapter_register_if)::get(
            this, "", "vif", adapter_register_vif))
      `uvm_fatal("no_interface", "no adapter_register_if named vif")
    opening = receiver_opening::type_id::create("opening");
    if (!uvm_config_db #(virtual fdi_if)::get(this, "fdi", "vif",
                                              opening.fdi_vif))
      `uvm_fatal("no_interface", "no fdi_if named vif")
    if (!uvm_config_db #(adapter_design_s)::get(this, "", "design", built))
      `uvm_fatal("no_design", "no adapter_design_s named design")
    bus_cfg = sideband_config::type_id::create("bus_cfg");
    stretch_timers();
    configure(fdi_cfg);
    configure(rdi_cfg);
    rdi_cfg.drops_old_messages = 1;
    rdi_cfg.raises_error_at_once = 1;
    rdi_cfg.keeps_clock_when_up = 1;
    fdi_cfg.role = LayerRoleLower;
    fdi_cfg.follows_speed = 1;
    bus_cfg.delay_unit = 1ns;
    bus_cfg.pm_response_delay.set_range(built.pm_watch + PM_ANSWER_MARGIN,
                                        built.pm_answer - PM_ANSWER_MARGIN);
    protocol_cfg.delay_unit = 1ns;
    protocol_cfg.stall_percent = 0;
    protocol_cfg.has_link_credits = 0;
    protocol_cfg.access_location = SidebandLocationFdi;
    uvm_config_db #(sideband_config)::set(this, "protocol_bus", "cfg",
                                          protocol_cfg);
    uvm_config_db #(layer_config)::set(this, "fdi", "cfg", fdi_cfg);
    uvm_config_db #(layer_config)::set(this, "rdi", "cfg", rdi_cfg);
    uvm_config_db #(sideband_config)::set(this, "bus", "cfg", bus_cfg);
    fdi = fdi_agent::type_id::create("fdi", this);
    rdi = rdi_agent::type_id::create("rdi", this);
    bus = layer_packet_agent::type_id::create("bus", this);
    protocol_bus = layer_packet_agent::type_id::create("protocol_bus", this);
    own = adapter_model_partner::type_id::create("own");
  endfunction

  local function void stretch_timers();
    exchange_percent = $urandom_range(LATE_PERCENT_MOST, PERCENT);
    handshake_percent = exchange_percent;
  endfunction

  local function bit is_over(int unsigned clocks, int unsigned percent);
    longint unsigned timeout = adapter_register_vif.adapter_cb.settings.timeout_cycles;
    return timeout != 0 && clocks > timeout * percent / PERCENT;
  endfunction

  // Environment that contains the model does the checks
  local function void configure(layer_config cfg);
    cfg.has_checks = 0;
    cfg.has_coverage = 0;
    cfg.loses_no_data = 1;
    cfg.irdy_after_stall_percent = PERCENT;
    cfg.carry_on_percent = 0;
    cfg.linkerror_residency = built.linkerror;
    cfg.has_separate_clocks = has_separate_clocks;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    bus.bus_sequencer = rdi.sequencer;
    rdi.packet_port.connect(message_imp);
    message_port.connect(bus.packet_imp);
    protocol_bus.bus_sequencer = fdi.sequencer;
    fdi.packet_port.connect(protocol_bus.packet_imp);
    fdi.event_port.connect(protocol_bus.event_imp);
    rdi.flit_port.connect(rdi_word_imp);
    rdi.lone_error_port.connect(rdi_word_imp);
    fdi.flit_port.connect(fdi_word_imp);
    fdi.event_port.connect(fdi_imp);
  endfunction

  virtual task run_phase(uvm_phase phase);
    speaker = sideband_remote_sequence::type_id::create("speaker");
    speaker.adapter = own;
    speaker.answers_rdi = 0;
    speaker.answers_training = 0;
    protocol_speaker =
        sideband_remote_sequence::type_id::create("protocol_speaker");
    down = adapter_forward_sequence::type_id::create("down");
    up = adapter_forward_sequence::type_id::create("up");
    fork
      opening.run();
      speaker.start(bus.sequencer);
      protocol_speaker.start(protocol_bus.sequencer);
      down.start(rdi.sequencer);
      up.start(fdi.sequencer);
    join_none
    start_over();
    forever begin
      @(adapter_register_vif.adapter_cb);
      if (adapter_register_vif.adapter_cb.reset !== 0 || rdi.link.in_reset ||
          fdi.link.in_reset) start_over();
      else step();
      adapter_register_vif.adapter_cb.reports <= reports;
    end
  endtask

  protected virtual function void start_over();
    arrivals.delete();
    arrival_times.delete();
    early_requests.delete();
    rdi_status = StatusReset;
    fdi_status = StatusReset;
    states_since_rdi = 0;
    states_since_fdi = 0;
    fdi_owes = LinkDepthUp;
    missed_exit = StatusReset;
    linkerror_exit_asked = 0;
    went_down = 0;
    link_error_asked = 0;
    retrain_asked = 0;
    settle_exits(LinkDepthDownByLinkError);
    owed_exit_commanded = LinkDepthUp;
    depth_since_down = LinkDepthUp;
    retrain_was_set = 0;
    rdi_was_stalled = 0;
    rdi_goal = RequestNop;
    link_was_shown = 0;
    start_is_wanted = 0;
    past_fdi_request = RequestNop;
    reports = '0;
    is_present = 0;
    shut_receiver();
    start_fdi_state();
    lose_link();
  endfunction

  local function void start_fdi_state();
    nop_seen = 0;
    is_asked = 0;
    exit_commanded = 0;
    exit_requested = 0;
    remote_agreed = 0;
    exit_clocks = 0;
  endfunction

  // FDI has reached this depth, which completes the pending exits up to it
  local function void settle_exits(link_depth_e depth);
    if (depth >= LinkDepthDownByLinkReset) owed_exits.delete(LinkDepthDownByLinkReset);
    if (depth >= LinkDepthDownByDisabled) begin
      owed_exits.delete(LinkDepthDownByDisabled);
      asks_for_disabled = 0;
    end
    if (depth >= owed_exit_commanded) owed_exit_commanded = LinkDepthUp;
  endfunction

  protected virtual function bit owes_exit(link_depth_e depth);
    return owed_exits.exists(depth) != 0;
  endfunction

  // Disabled has priority
  local function link_depth_e deepest_owed_exit();
    if (owes_exit(LinkDepthDownByDisabled)) return LinkDepthDownByDisabled;
    if (owes_exit(LinkDepthDownByLinkReset)) return LinkDepthDownByLinkReset;
    return LinkDepthUp;
  endfunction

  local function void lose_link();
    own.restart();
    early_requests.delete();
    bus.sequencer.release_all();
    exchange_clocks = 0;
    gave_up = 0;
    end_handshake();
    waited.delete();
    drop_words_down();
  endfunction

  // Open request keeps its elapsed time through a Retrain, and a new request
  // follows its response. Without an open request there is no response to wait
  // for
  protected virtual function void start_handshake_over();
    if (waits_for_remote) end_handshake();
    active_is_old = waited.exists(SidebandMsgLinkMgmtAdapter0ReqActive);
    remote_asked = own.was_asked();
  endfunction

  protected function void end_handshake();
    waited.delete(SidebandMsgLinkMgmtAdapter0ReqActive);
    waits_for_remote = 0;
    remote_asked = 0;
  endfunction

  protected virtual function void step();
    reports.exchange_invalid = 0;
    reports.timeout_valid = 0;
    follow_training();
    follow_rdi();
    follow_messages();
    follow_fdi();
    note_start_causes();
    follow_software();
    run_timers();
    steer_fdi();
    steer_rdi();
    fdi.driver.cfg.speed = rdi.link.speed;
    show_training();
    speaker.refuses_at_once = fdi.link.status == StatusRetrain;
    reports.link_state = fdi_status;
    reports.rdi_state = rdi_status;
    reports.exchange_passed = own.is_agreed();
  endfunction

  // "Training or retraining" is shown until FDI is in Active as well
  protected virtual function void show_training();
    fdi_adapter_driver driver;
    if (!$cast(driver, fdi.driver)) `uvm_fatal("driver", "not the Adapter's")
    driver.follows_link_training = 1;
    driver.link_trains = rdi.link.is_training ||
                         rdi.link.is_present && is_active(rdi_status) &&
                         fdi_status == StatusReset;
  endfunction

  local function void follow_training();
    bit had_link = has_link;
    has_link = rdi.link.is_present || rdi.link.is_training;
    if (has_link && !had_link) link_since = $realtime;
    if (had_link && !has_link) begin
      bus.sequencer.release_all();
      early_requests.delete();

      // State that FDI has kept since the last link completes the pending
      // exit to it
      settle_exits(link_depth(fdi.link.status));
    end
  endfunction

  local function void follow_rdi();
    bit [3:0] seen_on_fdi = states_since_rdi;
    logic [3:0] from = rdi_status;
    rdi_status = rdi.link.status;
    rdi_clocks = rdi_status == from ? rdi_clocks + 1 : 0;
    if (rdi_status == from) return;
    if (is_link_down(from)) link_down_until = rdi.link.status_since;
    states_since_rdi = 4'b1 << link_depth(fdi_status);
    states_since_fdi[link_depth(rdi_status)] = 1;
    if (link_depth(rdi_status) != LinkDepthUp && link_depth(from) == LinkDepthUp)
      depth_since_down = link_depth(fdi.link.status);
    if (is_active(rdi_status)) begin
      if (!is_active(from)) begin
        own.enter_rdi_active();
        while (early_requests.size() != 0)
          message_port.write(early_requests.pop_front());
      end
    end else if (is_link_down(rdi_status)) begin
      if (!is_link_down(from)) lose_link();
    end
    else begin
      own.leave_rdi_active();
      start_handshake_over();
    end
    if (rdi_status == StatusLinkError) drop_words_up();
    note_missed_exit();
    if (link_depth(rdi_status) > link_depth(fdi_status)) begin
      fdi_owes = link_depth(rdi_status);
      command_fdi(rdi_status);
    end else if (rdi_status == StatusRetrain && is_active(fdi_status))
      command_fdi(rdi_status);
  endfunction

  local function void note_missed_exit();
    if (rdi_status == StatusLinkError) begin
      missed_exit = StatusReset;
      linkerror_exit_asked = 0;
    end else if (fdi_status == StatusLinkError &&
                 link_depth(rdi_status) > link_depth(missed_exit))
      missed_exit = rdi_status;
  endfunction

  local function void follow_fdi();
    logic [3:0] from = fdi_status;
    fdi_status = fdi.link.status;
    if (fdi_status != from) begin
      states_since_rdi[link_depth(fdi_status)] = 1;
      states_since_fdi = 4'b1 << link_depth(rdi_status);
      if (link_depth(fdi_status) != LinkDepthUp) went_down = 1;
      if (link_depth(fdi_status) >= fdi_owes) fdi_owes = LinkDepthUp;
      if (from == StatusLinkError && missed_exit != StatusReset) begin
        fdi_owes = link_depth(missed_exit);
        command_fdi(missed_exit);
        missed_exit = StatusReset;
      end

      // FDI left LinkError in the same clock in which RDI entered it again
      if (from == StatusLinkError && rdi_status == StatusLinkError) begin
        fdi_owes = link_depth(rdi_status);
        command_fdi(rdi_status);
      end

      // RDI may have left Active while FDI was entering it
      if (is_active(fdi_status) && rdi_status == StatusRetrain)
        command_fdi(StatusRetrain);
      if (!(is_active(fdi_status) && is_active(from))) start_fdi_state();
      if (is_link_down(fdi_status)) drop_words_up();
      if (fdi_status == StatusLinkError) link_error_asked = 0;
      settle_exits(link_depth(fdi_status));
      if (link_depth(fdi_status) > depth_since_down)
        depth_since_down = link_depth(fdi_status);
    end
    if (fdi_status == StatusLinkReset && fdi.link.request == RequestDisabled)
    begin
      owed_exits[LinkDepthDownByDisabled] = 1;
      asks_for_disabled = 1;
    end
    if (fdi_status == StatusLinkError &&
        fdi.link.request == RequestActive && !fdi.link.asks_linkerror)
      linkerror_exit_asked = 1;
    if (fdi.link.asks_linkerror) linkerror_exit_asked = 0;
    if (fdi.link.request == RequestNop) nop_seen = 1;
    if (fdi.link.request == RequestActive && nop_seen) is_asked = 1;
    own.set_receiver(receiver_is_open);
    own.set_wanted(is_present && (is_asked || is_active(fdi_status)));
  endfunction

  local function void note_start_causes();
    link_was_shown = rdi_status == StatusReset &&
                     (link_was_shown || rdi.link.is_present);
    if (!is_link_down(rdi_status) || rdi_status == StatusLinkError)
      start_is_wanted = 0;
    if (fdi.link.request == RequestActive && past_fdi_request == RequestNop)
      start_is_wanted = 1;
    past_fdi_request = fdi.link.request;
  endfunction

  local function void follow_software();
    adapter_settings_s settings = adapter_register_vif.adapter_cb.settings;
    if (!own.has_advertised())
      own.capabilities.raw_format = settings.raw_format_enable;
    if (settings.retrain && !retrain_was_set && is_active(rdi_status) &&
        is_active(fdi_status)) ask_for_retrain();
    retrain_was_set = settings.retrain;
  endfunction

  protected virtual function void ask_for_retrain();
    give_rdi_goal(RequestRetrain);
  endfunction

  virtual function void write_fdi(layer_event item);
    if (item.kind == LayerEventPresenceChanged) is_present = item.now.pl_inband_pres;
    if (item.kind == LayerEventReceiverOpened) receiver_is_open = 1;
    if (item.kind inside {LayerEventReceiverClosing, LayerEventResetStarted}) shut_receiver();
    if (item.kind == LayerEventLinkErrorRaised) link_error_asked = 1;
    if (item.kind == LayerEventRequestChanged &&
        item.now.lp_state_req == RequestRetrain &&
        item.now.pl_state_sts == StatusActive) retrain_asked = 1;
  endfunction

  local function void drop_words_up();
    if (up != null) up.drop();
    fdi.driver.flush_data();
  endfunction

  local function void drop_words_down();
    if (down != null) down.drop();
    rdi.driver.flush_data();
  endfunction

  // Words that arrive from now on are dropped
  local function void shut_receiver();
    receiver_is_open = 0;
    own.set_receiver(0);
    drop_words_up();
  endfunction

  virtual function void write_message(sideband_packet packet);
    arrivals.push_back(packet);
    arrival_times.push_back($realtime);
  endfunction

  local function void follow_messages();
    while (arrivals.size() != 0 && arrival_times[0] < $realtime) begin
      void'(arrival_times.pop_front());
      hear(arrivals.pop_front());
    end
  endfunction

  // Adapter's own messages are SidebandDirectionToRemote on the bus
  protected virtual function void hear(sideband_packet packet);
    sideband_message_table messages = sideband_message_table::get();
    if (!is_message(packet.opcode)) begin
      if (has_link && packet.start_time > link_since)
        message_port.write(packet);
      return;
    end
    note_exit_request(packet);
    if (is_early_request(packet)) begin
      if (is_active(rdi_status)) message_port.write(packet);
      else early_requests.push_back(packet);
      return;
    end

    // Message of an earlier link is ignored
    if (is_link_down(rdi.link.status) || is_link_down(rdi_status) ||
        packet.start_time <= link_down_until) return;
    message_port.write(packet);
    if (packet.direction == SidebandDirectionToRemote) begin
      if (packet.message inside {SidebandMsgLinkMgmtAdapter0ReqActive,
                                 SidebandMsgLinkMgmtAdapter0ReqLinkReset,
                                 SidebandMsgLinkMgmtAdapter0ReqDisable})
        waited[packet.message] = 0;

      // Request whose transmission began in the Retrain belongs to the
      // previous entry, even if it ends once RDI is back in Active
      if (packet.message == SidebandMsgLinkMgmtAdapter0ReqActive)
        active_is_old = !is_active(rdi_status) ||
                        packet.start_time < rdi.link.status_since;
      return;
    end
    remote_agreed |= !packet.is_stall() && packet.message inside {
                         SidebandMsgLinkMgmtAdapter0RspLinkReset,
                         SidebandMsgLinkMgmtAdapter0RspDisable};
    if (packet.is_stall()) restart_wait(packet.message);
    else if (packet.message == SidebandMsgLinkMgmtAdapter0ReqActive) remote_asked = 1;
    foreach (waited[request])
      if (messages.answers(packet.message, request)) begin
        if (packet.is_stall()) waited[request] = 0;
        else if (request == SidebandMsgLinkMgmtAdapter0ReqActive && !active_is_old)
          waits_for_remote = 1;
        else waited.delete(request);
        break;
      end
  endfunction

  local function void restart_wait(sideband_msg_e message);
    if (message inside {SidebandMsgAdvCapAdapter, SidebandMsgFinCapAdapter, SidebandMsgAdvCapCxl,
                        SidebandMsgFinCapCxl,
                        SidebandMsgMultiProtAdvCapAdapter, SidebandMsgMultiProtFinCapAdapter})
      exchange_clocks = 0;
    if (message == SidebandMsgLinkMgmtAdapter0ReqActive && waited.exists(message))
      waited[message] = 0;
  endfunction

  // Timer for Active continues until the remote has sent its request as
  // well
  protected virtual function void run_timers();
    if (gave_up || is_link_down(rdi_status)) return;
    if (is_active(rdi_status) &&
        own.get_exit() == sideband_adapter_partner::ExitNone) time_exchange();
    if (own.get_exit() != sideband_adapter_partner::ExitNone) end_active_time();

    // Remote's request may be older than the last Retrain
    if (waits_for_remote && (remote_asked || is_active(fdi_status)))
      end_handshake();
    foreach (waited[request]) waited[request]++;
    foreach (waited[request])
      if (is_over(waited[request], handshake_percent) && !gave_up)
        report_wait(request);
  endfunction

  // Entry into Active is no longer needed once both dies agree on an exit
  protected virtual function void end_active_time();
    end_handshake();
  endfunction

  // Time of the exchange doesn't advance in Retrain
  local function void time_exchange();
    if (!own.is_agreed()) exchange_clocks++;
    if (own.has_failed()) begin
      reports.exchange_invalid = 1;
      give_up();
    end else if (is_over(exchange_clocks, exchange_percent))
      report_timeout(AdapterTimeoutExchange, AdapterWaitedForActive);
  endfunction

  local function void report_wait(sideband_msg_e request);
    case (request)
      SidebandMsgLinkMgmtAdapter0ReqLinkReset:
        report_timeout(AdapterTimeoutResponse, AdapterWaitedForLinkReset);
      SidebandMsgLinkMgmtAdapter0ReqDisable:
        report_timeout(AdapterTimeoutResponse, AdapterWaitedForDisabled);
      default:
        report_timeout(waits_for_remote ? AdapterTimeoutActiveEntry
                                        : AdapterTimeoutResponse, AdapterWaitedForActive);
    endcase
  endfunction

  protected function void report_timeout(adapter_timeout_e reason,
                                         adapter_waited_for_e waited_for);
    reports.timeout_valid = 1;
    reports.timeout_reason = reason;
    reports.timeout_waited_for = waited_for;
    give_up();
  endfunction

  protected virtual function void give_up();
    gave_up = 1;
    raise_link_error();
  endfunction

  // Request began on the present link, before RDI was in Active
  local function bit is_early_request(sideband_packet packet);
    return packet.direction == SidebandDirectionFromRemote &&
           !packet.is_stall() &&
           packet.message inside {SidebandMsgLinkMgmtAdapter0ReqLinkReset,
                                  SidebandMsgLinkMgmtAdapter0ReqDisable} &&
           has_link && packet.start_time > link_since &&
           (rdi_status == StatusReset ||
            is_active(rdi_status) && packet.start_time <= link_down_until);
  endfunction

  // Sideband still delivers messages that the remote sent before RDI went
  // down, and FDI may already have followed RDI down for them. With RDI in
  // Reset and no link present or in training, the message belongs to an earlier
  // link. On a link that is up or in training it is new, regardless of the
  // earlier states of FDI
  local function void note_exit_request(sideband_packet packet);
    link_depth_e reached = link_depth(rdi.link.status) == LinkDepthUp
                               ? link_depth(fdi.link.status) : depth_since_down;
    link_depth_e depth;
    if (packet.direction == SidebandDirectionToRemote ||
        rdi.link.status == StatusReset && !rdi.link.is_present &&
        !rdi.link.is_training) return;
    case (packet.message)
      SidebandMsgLinkMgmtAdapter0ReqLinkReset: depth = LinkDepthDownByLinkReset;
      SidebandMsgLinkMgmtAdapter0ReqDisable:   depth = LinkDepthDownByDisabled;
      default:                                 return;
    endcase
    if (reached < depth) owed_exits[depth] = 1;
  endfunction

  // FDI may only change its state after RDI or the remote has done so
  protected virtual function void steer_fdi();
    layer_permission permission = fdi.driver.permission;
    bit is_down = is_link_down(rdi_status) &&
                  !(rdi_status == StatusReset &&
                    (rdi.link.is_training || rdi.link.is_present));
    bit may_leave = own.may_leave() && !remote_may_send();
    keep_up_with_rdi();
    pass_on_stall();
    permission.obeys_when_absent = 1;
    permission.shows_presence = own.is_agreed();
    permission.set_entry(StatusActive,
                         own.is_in_active() && is_active(rdi_status) &&
                         !rdi.link.is_leaving);
    permission.set_entry(StatusRetrain, rdi_status == StatusRetrain);
    permission.set_entry(StatusLinkError, rdi_status == StatusLinkError);
    permission.set_entry(StatusLinkReset,
                         is_down || owed_exit_commanded == LinkDepthDownByLinkReset ||
                         fdi_owes == LinkDepthDownByLinkReset ||
                         may_leave && own.get_exit() ==
                         sideband_adapter_partner::ExitToLinkReset);
    permission.set_entry(StatusDisabled,
                         is_down || owed_exit_commanded == LinkDepthDownByDisabled ||
                         fdi_owes == LinkDepthDownByDisabled ||
                         may_leave && own.get_exit() ==
                         sideband_adapter_partner::ExitToDisabled);
    permission.set_entry(StatusReset, link_depth(fdi_status) != LinkDepthUp &&
                         !(fdi_status == StatusLinkReset &&
                           owes_exit(LinkDepthDownByDisabled)) &&
                         !(fdi_status == StatusLinkError &&
                           rdi_status == StatusLinkError) &&
                         (states_since_fdi >> link_depth(fdi_status)) != 0);
    if (may_leave) leave_with_remote();
    go_to_owed_exit();
  endfunction

  // With RDI down no agreement is needed. If FDI already follows RDI to that
  // depth, a second command would remain and keep FDI out of Active
  local function void go_to_owed_exit();
    link_depth_e target = deepest_owed_exit();
    if (target <= owed_exit_commanded || target <= fdi_owes ||
        !is_link_down(rdi_status) ||
        !(fdi_status inside {StatusLinkReset, StatusReset}) ||
        link_depth(fdi_status) >= target) return;
    command_fdi(target == LinkDepthDownByDisabled ? StatusDisabled
                                           : StatusLinkReset);
    owed_exit_commanded = target;
  endfunction

  // RDI can't hold back a word, and errors may fill every clock there until the
  // link retrains. The model may therefore lag only by a few words, and not at
  // all once RDI may leave, because FDI leaves with it
  local function void keep_up_with_rdi();
    layer_config habits = fdi.driver.cfg;
    int unsigned most = rdi.link.is_leaving ? 0 : WORDS_BEHIND_MOST;
    bit is_behind = fdi.driver.count_waiting_words() > most;
    if (is_behind == was_behind) return;
    was_behind = is_behind;
    if (is_behind) begin
      usual_valid_percent = habits.valid_percent;
      usual_gap = habits.gap_delay;
      habits.valid_percent = 100;
      habits.gap_delay = random_delay::type_id::create("no_gap");
    end else begin
      habits.valid_percent = usual_valid_percent;
      habits.gap_delay = usual_gap;
    end
  endfunction

  // FDI stays stalled until RDI shows whether it stays in Active
  local function void pass_on_stall();
    bit is_stalled = rdi.link.is_leaving;
    if (is_stalled && !rdi_was_stalled && is_active(fdi_status)) stall_fdi();
    rdi_was_stalled = is_stalled;
    fdi.driver.cfg.holds_stall = holds_fdi_stall();
  endfunction

  protected virtual function bit holds_fdi_stall();
    return rdi.link.is_leaving;
  endfunction

  local function void leave_with_remote();
    if (exit_commanded) return;
    case (own.get_exit())
      sideband_adapter_partner::ExitToLinkReset:
        if (link_depth(fdi_status) == LinkDepthUp) begin
          command_fdi(StatusLinkReset);
          exit_commanded = 1;
        end else ask_remote_to_leave();
      sideband_adapter_partner::ExitToDisabled:
        if (link_depth(fdi_status) <= LinkDepthDownByLinkReset) begin
          command_fdi(StatusDisabled);
          exit_commanded = 1;
        end
      default: ask_remote_to_leave();
    endcase
  endfunction

  // Response of this die alone doesn't end the words of the remote. They
  // end with the remote's own response, with RDI leaving Active, or at the
  // latest with the timeout
  local function bit remote_may_send();
    if (own.get_exit() == sideband_adapter_partner::ExitNone ||
        !is_active(fdi_status) || !is_active(rdi_status) || remote_agreed)
      return 0;
    exit_clocks++;
    return !is_over(exit_clocks, handshake_percent);
  endfunction

  local function void ask_remote_to_leave();
    if (!own.is_agreed() || exit_requested) return;
    if (fdi.link.request == RequestLinkReset)
      exit_requested =
          own.request_exit(sideband_adapter_partner::ExitToLinkReset);
    else if (fdi.link.request == RequestDisabled ||
             asks_for_disabled && owes_exit(LinkDepthDownByDisabled))
      exit_requested =
          own.request_exit(sideband_adapter_partner::ExitToDisabled);
  endfunction

  protected virtual function void steer_rdi();
    layer_permission permission = rdi.driver.permission;
    bit holds_next_link;

    // Request for LinkError has no effect if RDI is already in LinkError
    if (link_error_asked) begin
      link_error_asked = 0;
      if (rdi_status != StatusLinkError) raise_link_error();
    end
    if (retrain_asked && is_active(rdi_status)) ask_for_retrain();
    retrain_asked = 0;

    // Next link waits until FDI has entered all states that are still
    // pending
    holds_next_link = (deepest_owed_exit() != LinkDepthUp ||
                       missed_exit != StatusReset || waits_for_fdi()) &&
                      is_link_down(rdi_status);
    permission.asks_for_active = !holds_next_link && may_ask_for_active();
    if (link_depth(fdi_status) == LinkDepthUp ||
        (states_since_fdi >> link_depth(fdi_status)) != 0) begin
      // RDI can follow FDI from its present state. A request for Active would
      // take it to Reset first, and the exit would then take longer than the
      // rule allows
      if (!holds_next_link) give_rdi_goal(RequestActive);
    end else if (fdi_status == StatusLinkReset)
      give_rdi_goal(RequestLinkReset);
    else if (fdi_status == StatusDisabled) give_rdi_goal(RequestDisabled);
  endfunction

  protected virtual function bit waits_for_fdi();
    return fdi_owes != LinkDepthUp;
  endfunction

  protected virtual function bit may_ask_for_active();
    case (rdi_status)
      // FDI may have been entering Active when RDI left it
      StatusRetrain: return !is_active(fdi_status) &&
                             rdi_clocks > ENTRY_CLOCKS;
      StatusReset:
        return (link_was_shown || start_is_wanted) &&
               (!went_down || is_asked || wants_remote_to_leave() ||
                fdi_status == StatusReset && rdi.link.is_present);
      StatusLinkError: return linkerror_exit_asked;
      default:         return (states_since_rdi >> link_depth(rdi_status)) != 0;
    endcase
  endfunction

  // Remote may have started this training, and it has to agree to a deeper
  // state
  local function bit wants_remote_to_leave();
    logic [3:0] request = fdi.link.request;
    return (rdi.link.is_training || rdi.link.is_present) &&
           request inside {RequestLinkReset, RequestDisabled} &&
           link_depth(request) > link_depth(fdi_status);
  endfunction

  protected virtual function void give_rdi_goal(state_request_e goal);
    rdi_state_sequence change;
    if (goal == rdi_goal) return;

    // Driver returns to Active after a Retrain
    if (goal != RequestRetrain) rdi_goal = goal;
    change = rdi_state_sequence::type_id::create("change");
    change.goal = goal;
    fork
      change.start(rdi.sequencer);
    join_none
  endfunction

  protected function void raise_link_error();
    layer_link_error_sequence failure =
        layer_link_error_sequence::type_id::create("failure");
    fork
      failure.start(rdi.sequencer);
    join_none
  endfunction

  protected function void command_fdi(logic [3:0] target);
    layer_command_sequence command =
        layer_command_sequence::type_id::create("command");
    command.target = state_status_e'(target);
    fork
      command.start(fdi.sequencer);
    join_none
  endfunction

  // RDI may stall again before FDI has completed the first stall. A single
  // further stall then follows, because with one for each a LinkError would
  // have to wait for all of them
  local function void stall_fdi();
    if (is_stalling_fdi) return;
    is_stalling_fdi = 1;
    fork begin
      do begin
        layer_stall_sequence stall =
            layer_stall_sequence::type_id::create("stall");
        stall.start(fdi.sequencer);
      end while (rdi.link.is_leaving && is_active(fdi_status));
      is_stalling_fdi = 0;
    end join_none
  endfunction

  virtual function void write_fdi_word(layer_flit word);
    if (word.direction == LayerDirectionDownward && !is_link_down(rdi.link.status))
      void'(down.words.try_put(word));
  endfunction

  // Event may arrive after the word of the same clock
  protected function bit is_receiver_open();
    return receiver_is_open || opening.edges_open() != 0;
  endfunction

  virtual function void write_rdi_word(layer_flit word);
    if (word.direction == LayerDirectionUpward && is_receiver_open())
      void'(up.words.try_put(word));
  endfunction
endclass
