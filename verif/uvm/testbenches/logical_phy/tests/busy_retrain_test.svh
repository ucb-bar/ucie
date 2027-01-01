// Return to Active on both sides. The design's first word may be on the
// wire only once the remote has the design's complete
// {LinkMgmt.RDI.Rsp.Active}. The time from RDI's entry into Active to the
// remote's first word is logged
class entry_watch extends uvm_component;
  virtual control_if control_vif;

  uvm_analysis_imp_packet #(sideband_packet, entry_watch) packet_imp;
  uvm_analysis_imp_event #(layer_event, entry_watch) event_imp;
  uvm_analysis_imp_wire #(mainband_slice, entry_watch) sent_imp;
  uvm_analysis_imp_arriving #(mainband_slice, entry_watch) message_received_imp;

  localparam logic [3:0] LINKINIT_CODE = 4;
  localparam logic [3:0] ACTIVE_CODE = 5;

  // RDI enters Active with the design's response to the remote's request and
  // the remote's response to the design's request. A second response of the
  // design would take longer than this
  localparam realtime LONGEST_ENTRY = 100ns;
  int unsigned handshakes_judged;
  local bit has_local_response;
  local bit has_remote_answered;
  local realtime longest_entry;

  int unsigned entries_judged;

  // Times at which the design's response reached the remote, RDI entered
  // Active, and the first words arrived
  local realtime answered_at;
  local realtime active_at;
  local bit has_sent;
  local bit has_received;

  `uvm_component_utils(entry_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
    sent_imp = new("sent_imp", this);
    message_received_imp = new("message_received_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control",
                                                  control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual function void write_event(layer_event item);
    if (item.kind != LayerEventStatusChanged) return;
    if (item.now.pl_state_sts === StatusActive) active_at = $realtime;
    else begin
      has_local_response = 0;
      has_remote_answered = 0;
      answered_at = 0;
      active_at = 0;
      has_sent = 0;
      has_received = 0;
    end
  endfunction

  // The monitor reports a packet after its last bit
  virtual function void write_packet(sideband_packet t);
    if (t.message != SidebandMsgLinkMgmtRdiRspActive || t.is_stall() ||
        is_unreadable(t)) return;
    if (t.direction == SidebandDirectionToRemote && answered_at == 0) answered_at = $realtime;
    if (has_local_response && has_remote_answered || active_at != 0) return;
    if (t.direction == SidebandDirectionToRemote) has_local_response = 1;
    else has_remote_answered = 1;
    if (has_local_response && has_remote_answered) fork
      judge_entry();
    join_none
  endfunction

  local task judge_entry();
    realtime agreed_at = $realtime;
    fork
      begin
        fork
          wait (active_at != 0 || !has_remote_answered);
          #(LONGEST_ENTRY);
        join_any
        disable fork;
      end
    join
    if (!has_remote_answered) return;
    judging_log::note(get_name());
    handshakes_judged++;
    if ($realtime - agreed_at > longest_entry)
      longest_entry = $realtime - agreed_at;
    if (active_at == 0)
      `uvm_error("active_with_first_resp", $sformatf(
          "expected Active within %0t of the handshake at %0t, actual %s",
          LONGEST_ENTRY, agreed_at, "none"))
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("state_entries", $sformatf(
        "%0d handshakes checked, Active %0t after one at most",
        handshakes_judged, longest_entry), UVM_LOW)
  endfunction

  // Patterns of the training raise Valid as well
  virtual function void write_wire(mainband_slice t);
    realtime first;
    if (has_sent || !(control_vif.link_state inside {LINKINIT_CODE, ACTIVE_CODE}) ||
        !find_valid(t, first)) return;
    has_sent = 1;
    entries_judged++;
    if (answered_at == 0 || first < answered_at)
      `uvm_error("word_after_resp", $sformatf(
          "expected no word before the end of the design's Rsp.Active, actual %0t and %0t",
          first, answered_at))
    else
      `uvm_info("state_entry", $sformatf(
          "the design's first word %.1f ns after the design's response",
          (first - answered_at) / 1ns), UVM_LOW)
  endfunction

  virtual function void write_arriving(mainband_slice t);
    realtime first;
    if (has_received || !find_valid(t, first) ||
        !(control_vif.link_state inside {LINKINIT_CODE, ACTIVE_CODE})) return;
    has_received = 1;
    `uvm_info("state_entry", active_at == 0 ? "the remote's first word came first" :
              $sformatf("the remote's first word %.1f ns after Active",
                        (first - active_at) / 1ns), UVM_LOW)
  endfunction

  local function bit find_valid(mainband_slice t, output realtime first);
    if (t.drives.valid)
      foreach (t.levels[ui])
        if (t.levels[ui].valid) begin
          first = t.start + ui * t.unit_interval();
          return 1;
        end
    return 0;
  endfunction
endclass

// Both Adapters access each other's registers during a whole Retrain, so
// each message of the training may have to wait for one of their packets. The
// remote then sends its requests first, and neither die may require to be
// first. Data waits on both sides and is sent as soon as it is allowed, and all
// responses are immediate
class busy_retrain_test extends link_up_test;
  localparam int unsigned RETRAINS = 5;
  localparam int unsigned ACCESSES_MOST = 6;

  // 1 if each Adapter has a single request open at a time, as with the mailbox
  local bit has_single_requests;

  // End of the accesses, either with the Retrain or when LINKINIT starts. In
  // the second case only pending packets precede the messages that lead to
  // Active, and the remote's first word arrives as early as possible
  typedef enum int {TrafficEndRetrainEnd, TrafficEndLinkInitStart} traffic_end_e;

  protected bit is_retraining;
  protected int unsigned accesses_done;
  local entry_watch watch;

  // Maximum number of additional Retrains until a message for a Retrain had to
  // wait in both cases
  localparam int unsigned EXTRA_MOST = 16;
  protected held_back_watch waits;

  `uvm_component_utils(busy_retrain_test)

  covergroup retrains with function sample(bit is_requested_by_remote,
                                           traffic_end_e traffic, bit is_eager);
    option.per_instance = 1;
    option.comment = "MBTRAIN-01, a Retrain beside register accesses";
    requested_by_remote: coverpoint is_requested_by_remote;
    accesses: coverpoint traffic;
    eager: coverpoint is_eager;
    ends: cross accesses, eager;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    retrains = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.sideband.response_delay.set_range(0, 0);
    has_single_requests = $get_initial_random_seed() % 3 == 0;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = entry_watch::type_id::create("watch", this);
    waits = held_back_watch::type_id::create("waits", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    env.sideband.packet_port.connect(waits.analysis_export);
    env.to_remote.unspoiled_port.connect(watch.sent_imp);
    env.from_remote.far_port.connect(watch.message_received_imp);
  endfunction

  virtual task run_stimulus();
    env.forwarded_down.has_single_requests = has_single_requests;
    super.run_stimulus();
    run_retrains();
  endtask

  protected virtual task run_retrains();
    for (int unsigned i = 0; i < RETRAINS; i++) retrain_beside_accesses(i[0]);
    for (int unsigned side = 0; side < 2; side++) make_one_wait(side[0]);
  endtask

  // Request of a Retrain that the design starts, its response to the
  // remote's Retrain request, and the messages for Active after either
  local task make_one_wait(bit is_requested_by_remote);
    sideband_msg_e message = is_requested_by_remote ? SidebandMsgLinkMgmtRdiRspRetrain :
                                                      SidebandMsgLinkMgmtRdiReqRetrain;
    int unsigned extra;
    while ((!waits.held_back.exists(message) ||
            waits.count(SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiRspActive) == 0)
           && extra < EXTRA_MOST) begin
      retrain_beside_accesses(is_requested_by_remote);
      extra++;
    end
    `uvm_info("time_waited_summary", $sformatf(
        "%s %0d times, those for Active %0d, after %0d more", message.name(),
        waits.count(message, message) / 2,
        waits.count(SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiRspActive), extra),
        UVM_LOW)
    if (extra == EXTRA_MOST)
      `uvm_error("message_waits", $sformatf(
          "expected %s and one for Active that wait behind an access, actual none in %0d",
          message.name(), extra))
  endtask

  // Early Adapter has words ready in the first cycle of Active, before the
  // two Adapters have completed their handshake. RDI itself doesn't forbid this
  local task retrain_beside_accesses(bit is_requested_by_remote);
    traffic_end_e traffic = traffic_end_e'($urandom_range(TrafficEndLinkInitStart));
    bit is_eager = $urandom_range(1);
    retrains.sample(is_requested_by_remote, traffic, is_eager);
    `uvm_info("link_error_episode", $sformatf("%s, eager 0b%0b", traffic.name(), is_eager),
              UVM_LOW)
    is_retraining = 1;
    fork
      while (is_retraining) use_registers(env.sideband.sequencer);
      while (is_retraining)
        use_registers(env.adapter_messages.bus.sequencer);
      begin
        if (is_requested_by_remote) begin
          env.remote.request_retrain();
          wait (env.remote.status.state == StatePhyRetrain);
        end else request_local_retrain();
        fork
          bring_up_link();
          env.remote.data_source.send_words(WORDS_FROM_REMOTE);
          begin
            if (!is_eager) env.adapter_messages.partner.wait_for_active();
            send_burst();
          end
          if (traffic == TrafficEndLinkInitStart) begin
            wait (env.remote.status.state == StateLinkInit);
            is_retraining = 0;
          end
        join
        wait (env.remote.status.state == StateActive);
        is_retraining = 0;
      end
    join
    exchange_data();
  endtask

  local task send_burst();
    rdi_data_sequence burst = rdi_data_sequence::type_id::create("burst");
    if (!burst.randomize()) `uvm_fatal("randomize_failed", "burst")
    burst.start(env.adapter.sequencer);
  endtask

  protected task use_registers(sideband_sequencer sequencer);
    sideband_register_sequence access =
        sideband_register_sequence::type_id::create("access");
    if (!access.randomize() with {
          accesses inside {[1:(has_single_requests ? 1 : ACCESSES_MOST)]};})
      `uvm_fatal("randomize_failed", "accesses")
    access.start(sequencer);
    accesses_done++;
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("busy_retrains", $sformatf("%0d bursts of accesses beside them",
                                         accesses_done), UVM_LOW)
  endfunction
endclass
