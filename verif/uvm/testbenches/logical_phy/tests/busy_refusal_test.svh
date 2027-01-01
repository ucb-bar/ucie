// Time that the design needs to refuse a power state, from the last bit of the
// request to the last bit of the response
class refusal_watch extends uvm_subscriber #(sideband_packet);
  // "Once a Physical Layer receives a PM request sideband message, it must
  // respond to it within 2 us", which the remote measures at the last bit
  localparam realtime LONGEST_ANSWER = 2us;

  // Limit of the testbench, because the spec has no value. A remote with
  // continuous requests may delay a request of the design by no more than this
  localparam int unsigned REFUSALS_AHEAD = 2;

  // Delay that the wrapper of the injected faults adds to the output
  local realtime sideband_delay;

  realtime longest;
  realtime shortest = 1s;

  // Accessible to the injected faults, which have to detect a late response
  static realtime request_time;

  // 1 if the remote sends its next request directly after a refusal. Such a
  // remote violates its own time limit, and the design's limit isn't checked
  static bit is_consecutive_request;
  int unsigned refusals;

  // Set while the local Adapter requests a Retrain that isn't sent yet
  static bit waits_for_retrain;
  static int unsigned refusals_queued_before;
  realtime retrain_wanted_at;
  int unsigned most_queued_before;

  // Packets of the design in this interval, and those of the slowest response
  local string packets;
  string slowest;

  `uvm_component_utils(refusal_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void want_retrain();
    retrain_wanted_at = $realtime;
    refusals_queued_before = 0;
    waits_for_retrain = 1;
  endfunction

  local function void judge_order(sideband_packet t);
    if (!is_message(t.opcode) || !waits_for_retrain) return;
    if (t.message == SidebandMsgLinkMgmtRdiReqRetrain) waits_for_retrain = 0;
    if (t.message != SidebandMsgLinkMgmtRdiRspPmnak ||
        t.start_time - sideband_delay < retrain_wanted_at) return;
    refusals_queued_before++;
    if (refusals_queued_before > most_queued_before) most_queued_before = refusals_queued_before;
    if (refusals_queued_before > REFUSALS_AHEAD)
      `uvm_error("retrain_after_refusals", $sformatf(
          "expected Req.Retrain after %0d Rsp.PMNAK at most, actual %0d",
          REFUSALS_AHEAD, refusals_queued_before))
  endfunction

  // The monitor reports a packet after its last bit
  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionFromRemote &&
        t.message inside {SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2}) begin
      if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                           sideband_delay))
        sideband_delay = 0;
      if (!is_consecutive_request) request_time = $realtime + sideband_delay;
      packets = "";
    end
    if (t.direction == SidebandDirectionToRemote) begin
      judge_order(t);
      if (is_message(t.opcode) && t.message == SidebandMsgLinkMgmtRdiRspPmnak)
        refusals++;
    end
    if (t.direction != SidebandDirectionToRemote || request_time == 0) return;
    packets = {packets, $sformatf(" %s to %0d,", is_message(t.opcode) ?
        t.message.name() : t.opcode.name(), ($realtime - request_time) / 1ns)};
    if (t.message != SidebandMsgLinkMgmtRdiRspPmnak || !is_message(t.opcode)) return;
    if ($realtime - request_time > LONGEST_ANSWER)
      `uvm_error("refusal_at_remote_in_time", $sformatf(
          "expected Rsp.PMNAK at the remote within %0t, actual %0t",
          LONGEST_ANSWER, $realtime - request_time))
    if ($realtime - request_time > longest) begin
      longest = $realtime - request_time;
      slowest = packets;
    end
    if ($realtime - request_time < shortest) shortest = $realtime - request_time;
    request_time = 0;
  endfunction
endclass

// Only packets with data, because the design sends those for both Adapters.
// They are writes of the local Adapter and completions for the remote's reads
class long_access_sequence extends sideband_register_sequence;
  bit is_ours;

  `uvm_object_utils(long_access_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet;
    do packet = super.make_request(free_tag);
    while (!(packet.opcode inside {SidebandOpcodeMemoryWrite64,
                                   SidebandOpcodeConfigurationWrite64} &&
                 is_ours ||
             packet.opcode inside {SidebandOpcodeMemoryRead64, SidebandOpcodeConfigurationRead64} &&
                 !is_ours));
    return packet;
  endfunction
endclass

// The remote requests a power state while its recalibration runs, directly
// before the design starts a Retrain, or directly before messages that the PHY
// has to send before its response. Both Adapters access registers of the other
// die without a gap. The response still has to be sent in time, and the link
// has to continue as if the request hadn't occurred. rdi_messages checks the
// time from the last bit of the request to the first one of the response, and
// refusal_watch the time to the last one. In other rounds the remote repeats
// its request directly after each refusal, and the local Adapter's Retrain
// still has to complete
class busy_refusal_test extends link_up_test;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned ACCESSES = 20;

  // This number of accesses completes soon after the Retrain
  localparam int unsigned ACCESSES_IN_RETRAIN = 6;

  // This number also completes soon after the Retrain, and some of the accesses
  // are pending at any time
  localparam int unsigned LONG_ACCESSES = 8;
  localparam int unsigned SEQUENCES = 2;
  localparam int unsigned ADJUSTMENTS_MOST = 2;

  // Time until packets of both Adapters wait in the design
  localparam realtime FILLING_TIME = 2us;
  localparam int unsigned RECALIBRATION_NS_MOST = 1000;

  // Longer than the time limit of a response
  localparam int unsigned ANSWER_NS_MOST = 2100;

  // Time from the end of the request to the start of the messages before the
  // response, which is due after 1 us
  localparam int unsigned AHEAD_NS_LEAST = 300;
  localparam int unsigned AHEAD_NS_MOST = 1000;
  localparam realtime QUICK_LOOK = 1ns;

  localparam int unsigned ROUNDS_IN_A_ROW = 4;
  localparam int unsigned ASKED_MOST = 6;

  // Including the request that is pending when the local Adapter's request
  // arrives, three or more
  localparam int unsigned REFUSED_BEFORE_LEAST = 2;
  localparam int unsigned REFUSED_BEFORE_MOST = 3;

  typedef enum int {SleepReqDuringRecalibration, SleepReqBeforeRetrain, SleepReqBeforeResp,
                SleepReqConsecutive} sleep_req_moment_e;

  // 1 if each Adapter has a single request open at a time, as with the mailbox.
  // The sideband then has gaps
  protected bit has_single_requests;
  local bit is_busy;
  local sleep_req_moment_e moment;
  local int unsigned most_requests;
  local exit_watch watch;
  local refusal_watch times;

  `uvm_component_utils(busy_refusal_test)

  covergroup refusals with function sample(sleep_req_moment_e moment, bit is_l2,
                                           bit is_single);
    option.per_instance = 1;
    option.comment = "A power state refused beside other sideband traffic";
    asked: coverpoint moment;
    state: coverpoint is_l2;
    single: coverpoint is_single;
    all: cross asked, state, single;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    refusals = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.sideband.response_delay.set_range(0, 0);
    has_single_requests = $get_initial_random_seed() % 3 == 0;
    cfg.adjusts_at_runtime = 1;
    cfg.remote.adjusts_at_runtime = 1;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
    times = refusal_watch::type_id::create("times", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    env.sideband.packet_port.connect(times.analysis_export);
  endfunction

  virtual task run_stimulus();
    control_vif.recal_enable = 1;
    env.forwarded_down.has_single_requests = has_single_requests;
    super.run_stimulus();
    refuse_once();
    for (int unsigned i = 0; i < ROUNDS_IN_A_ROW; i++)
      refuse_beside_accesses(SleepReqConsecutive, i % 2 == 1);
  endtask

  protected virtual task refuse_once();
    for (int unsigned i = 0; i < ROUNDS; i++)
      refuse_beside_accesses(i % 2 == 1 ? SleepReqBeforeResp :
                                          sleep_req_moment_e'(i / 2 % 2),
                             i / 4 % 2 == 1);
  endtask

  // Other messages that the design has to send before its response
  protected virtual function bit joins_retrain();
    return $urandom_range(2) == 0;
  endfunction

  protected virtual function bit joins_local_handshake();
    return $urandom_range(1);
  endfunction

  protected task refuse_beside_accesses(sleep_req_moment_e moment, bit is_l2);
    this.moment = moment;
    `uvm_info("link_error_episode", moment.name(), UVM_LOW)
    is_busy = 1;
    watch.start_over();
    fork
      keep_busy(env.sideband.sequencer);
      keep_busy(env.adapter_messages.bus.sequencer);
      begin
        #(FILLING_TIME);
        if (moment == SleepReqBeforeResp) send_before_answer(is_l2);
        else if (moment == SleepReqConsecutive) refuse_in_a_row(is_l2);
        else if (moment == SleepReqDuringRecalibration) fork
          env.remote.recalibration.calibrate(ADJUSTMENTS_MOST);
          begin
            #($urandom_range(RECALIBRATION_NS_MOST) * 1ns);
            request_sleep(is_l2);
          end
        join
        else begin
          fork
            request_sleep(is_l2);
            begin
              #($urandom_range(ANSWER_NS_MOST) * 1ns);
              request_local_retrain();
            end

            // State may be over before the design's response arrives
            wait (env.remote.status.state == StatePhyRetrain);
          join
          bring_up_link();
          wait (env.remote.status.state == StateActive);
        end
        is_busy = 0;
      end
    join
    refusals.sample(moment, is_l2, has_single_requests);
    exchange_data();
  endtask

  // Each of them starts at any time before the response, so that some directly
  // precede it
  local task send_before_answer(bit is_l2);
    bit has_retrain = joins_retrain();
    bit has_local_request_pending = joins_local_handshake();
    times.request_time = 0;
    env.remote.recalibration.look_time = QUICK_LOOK;
    fork
      request_sleep(is_l2);
      begin
        wait_until_queued();
        env.remote.recalibration.calibrate(0);
      end
      if (has_local_request_pending) begin
        wait_until_queued();
        calibrate_local();
      end
      if (has_retrain) begin
        wait_until_queued();
        request_local_retrain();
      end
      if (has_retrain) wait (env.remote.status.state == StatePhyRetrain);
    join
    env.remote.recalibration.look_time = 0;
    if (!has_retrain) return;
    bring_up_link();
    wait (env.remote.status.state == StateActive);
  endtask

  local task refuse_in_a_row(bit is_l2);
    int unsigned known = times.refusals;
    int unsigned refused_first = $urandom_range(REFUSED_BEFORE_MOST,
                                                REFUSED_BEFORE_LEAST);
    refusal_watch::refusals_queued_before = 0;
    refusal_watch::is_consecutive_request = 1;
    fork
      send_consecutive_requests(is_l2);
      begin
        wait (times.refusals >= known + refused_first);
        #($urandom_range(ANSWER_NS_MOST) * 1ns);
        fork
          begin
            wait (rdi_vif.lp_state_req === RequestRetrain);
            times.want_retrain();
          end
          request_local_retrain();
        join
      end
      wait (env.remote.status.state == StatePhyRetrain);
    join
    bring_up_link();
    wait (env.remote.status.state == StateActive);
    refusal_watch::is_consecutive_request = 0;
  endtask

  // Until the design's Retrain is complete, or for more attempts than the
  // Retrain may take
  local task send_consecutive_requests(bit is_l2);
    sideband_msg_e request = is_l2 ? SidebandMsgLinkMgmtRdiReqL2 :
                                         SidebandMsgLinkMgmtRdiReqL1;
    for (int unsigned i = 0; i < REFUSED_BEFORE_MOST + ASKED_MOST; i++) begin
      int unsigned known = times.refusals;
      env.remote.request_state(request);
      if (i >= most_requests) most_requests = i + 1;
      wait (times.refusals > known || env.remote.status.state != StateActive);
      if (!is_in_active()) return;
    end
  endtask

  local task wait_until_queued();
    wait (times.request_time != 0);
    #($urandom_range(AHEAD_NS_MOST, AHEAD_NS_LEAST) * 1ns);
  endtask

  local task calibrate_local();
    @(control_vif.cb);
    control_vif.cb.recal_start <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_start <= 0;
    do @(control_vif.cb);
    while (control_vif.cb.recal_is_tracking !== 1 && is_in_active());
    control_vif.cb.recal_finish <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_finish <= 0;
    do @(control_vif.cb); while (control_vif.cb.recal_busy !== 0);
  endtask

  local function bit is_in_active();
    return env.remote.status.state == StateActive;
  endfunction

  local task request_sleep(bit is_l2);
    env.remote.request_state(is_l2 ? SidebandMsgLinkMgmtRdiReqL2 :
                                     SidebandMsgLinkMgmtRdiReqL1);
    fork
      begin
        fork
          while (!watch.has_answered(SidebandMsgLinkMgmtRdiRspPmnak)) @(control_vif.cb);
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
    if (!watch.has_answered(SidebandMsgLinkMgmtRdiRspPmnak))
      `uvm_error("busy_sleep_refused", "expected Rsp.PMNAK, actual none")
  endtask

  local task keep_busy(sideband_sequencer sequencer);
    fork
      begin
        repeat (has_single_requests ? 1 : SEQUENCES)
          fork
            while (is_busy) use_registers(sequencer);
          join_none
        wait fork;
      end
    join
  endtask

  local task use_registers(sideband_sequencer sequencer);
    sideband_register_sequence access =
        sideband_register_sequence::type_id::create("access");
    long_access_sequence long_ones =
        long_access_sequence::type_id::create("long_ones");
    if (moment inside {SleepReqBeforeResp, SleepReqConsecutive}) begin
      long_ones.is_ours = sequencer != env.sideband.sequencer;
      access = long_ones;
    end
    if (!access.randomize() with {
          accesses == (has_single_requests ? 1 :
                       moment == SleepReqBeforeRetrain ? ACCESSES_IN_RETRAIN :
                       moment == SleepReqDuringRecalibration ? ACCESSES :
                       LONG_ACCESSES);})
      `uvm_fatal("randomize_failed", "accesses")
    access.start(sequencer);
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (most_requests <= REFUSED_BEFORE_LEAST || times.most_queued_before == 0)
      `uvm_error("retrain_order", $sformatf(
          "expected a Retrain among over %0d requests, actual %0d and %0d %s",
          REFUSED_BEFORE_LEAST, most_requests, times.most_queued_before, "before it"))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("refusal_times", $sformatf(
        "%0t to %0t, the slowest behind%s", times.shortest, times.longest,
        times.slowest), UVM_LOW)
    `uvm_info("retrain_order", $sformatf(
        "Req.Retrain after %0d Rsp.PMNAK at most, requested %0d times in a row",
        times.most_queued_before, most_requests), UVM_LOW)
  endfunction
endclass
