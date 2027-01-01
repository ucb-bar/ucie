// Remote's {TRAINERROR Entry req} arrives with a single bit error or on an
// undefined route. It arrives in SBINIT before the design has detected the
// pattern, in SBINIT after that, in a TRAINERROR that the design entered from
// SBINIT, and later. That request gets no response and takes RDI to LinkError.
// A valid one directly after it gets a response
class broken_end_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;

  // Starts at the remote's pattern. The design needs two patterns
  localparam int unsigned BEFORE_PATTERN_NS = 150;

  // Time from the design's first message to the end of SBINIT
  localparam int unsigned END_OF_SBINIT_NS = 250;
  localparam int unsigned IN_TRAINERROR_NS = 10000;
  localparam int unsigned IN_STATE_NS = 1000;

  // Design ends a link or a training with one exchange, whose messages may
  // wait for others
  localparam realtime TIME_TO_LINKERROR = 3us;

  typedef enum int {
      ResetMomentPatternSearch, ResetMomentSbInitSend, ResetMomentTrainErrorAfterSbInit,
      ResetMomentPacketReceive} reset_moment_e;

  // Each fault in each position, once per run
  typedef struct {
    reset_moment_e place;
    header_fault_e flaw;
  } case_s;
  local case_s cases[$];

  local virtual rdi_if rdi_vif;
  local slow_stall_driver driver;
  local exit_watch watch;
  local message_spoiler spoiler;
  local broken_message_catcher catcher;

  `uvm_component_utils(broken_end_test)

  covergroup flaws with function sample(reset_moment_e place, header_fault_e flaw,
                                        bit is_followed);
    option.per_instance = 1;
    option.comment = "{TRAINERROR Entry req} with one bit wrong";
    in_place: coverpoint place;
    wrong: coverpoint flaw;
    followed: coverpoint is_followed;
    ways: cross in_place, wrong, followed {
      ignore_bins not_sent = binsof(wrong) intersect {HeaderFaultRoute} &&
                             binsof(in_place) intersect {ResetMomentPatternSearch};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    flaws = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.sideband.error_injection_enabled = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        slow_stall_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  virtual task run_stimulus();
    spoiler = env.remote.messages.spoiler;
    catcher = broken_message_catcher::type_id::create("catcher");
    catcher.spoiler = spoiler;
    uvm_report_cb::add(null, catcher);
    routed_packet_sequence::allow_invalid_routes();
    super.run_stimulus();
    end_link();
    list_cases();
    foreach (cases[i]) begin
      break_request(cases[i].place, cases[i].flaw);
      if ($urandom_range(1)) continue;
      bring_up_link();
      exchange_data();
      end_link();
    end
    bring_up_link();
    exchange_data();
  endtask

  // While the design searches for the pattern it isn't required to detect the
  // source of a word
  local function void list_cases();
    for (reset_moment_e place = place.first(); ; place = place.next()) begin
      for (header_fault_e flaw = flaw.first(); ; flaw = flaw.next()) begin
        if (flaw != HeaderFaultRoute || place != ResetMomentPatternSearch)
          cases.push_back('{place, flaw});
        if (flaw == flaw.last()) break;
      end
      if (place == place.last()) break;
    end
    cases.shuffle();
  endfunction

  local task break_request(reset_moment_e place, header_fault_e flaw);
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    uvm_event near = uvm_event_pool::get_global("broken_header_is_near");
    bit is_followed = $urandom_range(1);
    active.goal = RequestActive;
    fork
      active.start(env.adapter.sequencer);
    join_none
    wait (rdi_vif.pl_state_sts === StatusReset && rdi_vif.pl_phyinrecenter === 1);
    watch.start_over();
    wait (env.remote.status.state == StateSbInit);
    reach(place);

    // Remote may already be in a later state
    place = place_of(place);
    `uvm_info("corrupted_end_handshake", $sformatf("%s in %s%s", flaw.name(), place.name(),
        is_followed ? ", followed by a valid one" : ""), UVM_LOW)
    if (place == ResetMomentPacketReceive) near.trigger();
    catcher.start_fault();
    spoiler.leaves_end_unanswered = 0;
    spoiler.note_fault(MessageFaultParityError, env.remote.status.state,
                       SidebandMsgTrainErrorEntryReq);
    fork
      begin
        fork
          env.remote.messages.send_flawed_message(
              SidebandMsgTrainErrorEntryReq, flaw, place == ResetMomentTrainErrorAfterSbInit);
          wait (env.remote.status.state == StateReset);
        join_any
        disable fork;
      end
    join
    flaws.sample(place, flaw, is_followed);
    if (is_followed && env.remote.status.state != StateReset)
      -> spoiler.abandons_training;
    await_linkerror();
    wait (env.remote.status.state == StateReset);
    wait (rdi_vif.pl_state_sts !== StatusLinkError &&
          env.remote.status.state inside {StateReset, StateSbInit});
  endtask

  local task reach(reset_moment_e place);
    case (place)
      ResetMomentPatternSearch: #($urandom_range(BEFORE_PATTERN_NS) * 1ns);
      ResetMomentSbInitSend, ResetMomentTrainErrorAfterSbInit: begin
        while (!watch.has_answered(SidebandMsgSbInitOutOfReset)) @(rdi_vif.monitor_cb);
        #($urandom_range(END_OF_SBINIT_NS) * 1ns);
        if (place == ResetMomentSbInitSend) return;
        driver.breaks_link = 1;
        wait (rdi_vif.pl_state_sts === StatusLinkError);
        #($urandom_range(IN_TRAINERROR_NS) * 1ns);
      end
      default: begin
        training_state_e state;
        if (!std::randomize(state) with {
          state inside {StateMbInitParam, StateMbInitCal, StateMbInitRepairClk,
                        StateMbInitRepairMb, StateMbTrainDataVref, StateMbTrainSpeedIdle,
                        StateMbTrainRxDeskew, StateLinkInit, StateActive};
        })
          `uvm_fatal("randomize_failed", "no legal value of state")
        wait (env.remote.status.state == state);
        #($urandom_range(IN_STATE_NS) * 1ns);
      end
    endcase
  endtask

  local function reset_moment_e place_of(reset_moment_e wanted);
    if (wanted == ResetMomentTrainErrorAfterSbInit)
      return env.training_ends.leaves_from_sbinit() ? wanted : ResetMomentPacketReceive;
    if (env.remote.status.state != StateSbInit) return ResetMomentPacketReceive;
    return watch.has_answered(SidebandMsgSbInitOutOfReset) ? ResetMomentSbInitSend :
                                                     ResetMomentPatternSearch;
  endfunction

  local task await_linkerror();
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError);
          #(TIME_TO_LINKERROR);
        join_any
        disable fork;
      end
    join
    if (rdi_vif.pl_state_sts !== StatusLinkError)
      `uvm_error("corrupted_message_ends_link", $sformatf(
          "expected LinkError within %0t of the broken request, actual none",
          TIME_TO_LINKERROR))
  endtask
endclass
