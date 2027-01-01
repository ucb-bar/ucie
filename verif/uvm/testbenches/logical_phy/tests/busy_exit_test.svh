// Both Adapters access each other's registers during each transition of RDI
// except the Retrain, which has a separate test, and during the following
// training. Each message for a transition may therefore have to wait behind
// their packets, and the design must not treat a pending message as sent
class busy_exit_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 6;
  localparam int unsigned ACCESSES_MOST = 6;

  // 1 if each Adapter has a single request open at a time, as with the mailbox
  local bit has_single_requests;
  localparam int unsigned PAUSE_NS_MOST = 1500;
  localparam realtime REFUSALS_OVER = 1us;

  // Time for the last bit and the pins of RDI to settle
  localparam realtime REST = 100ns;

  typedef enum int {
    BusyExitLocalLinkReset, BusyExitLocalDisabled, BusyExitLocalLinkError, BusyExitLocalL1,
        BusyExitLocalL2,
    BusyExitRemoteLinkReset, BusyExitRemoteDisabled, BusyExitRemoteLinkError, BusyExitRemoteL1,
        BusyExitRemoteL2
  } busy_exit_e;

  localparam int unsigned WAYS = BusyExitRemoteL2 + 1;

  // Transition is repeated if its message didn't meet a packet of the local
  // Adapter
  localparam int unsigned TRIES_MOST = 10;
  local held_back_watch waits;

  local exit_watch watch;
  local bit is_busy;

  // RDI is down, and the PHY may still have packets of the old link
  local bit has_stale_packets;
  local int unsigned bursts_done;

  `uvm_component_utils(busy_exit_test)

  covergroup exits with function sample(busy_exit_e way, bit has_waited);
    option.per_instance = 1;
    option.comment = "transitions of RDI whose message waits behind an access";
    asked: coverpoint way;
    waited: coverpoint has_waited {bins yes = {1};}
    both: cross asked, waited {
      // Design refuses these two on its own
      ignore_bins no_message = binsof(asked) intersect {BusyExitLocalL1, BusyExitLocalL2};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    exits = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
    waits = held_back_watch::type_id::create("waits", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    env.sideband.packet_port.connect(waits.analysis_export);
  endfunction

  virtual task run_stimulus();
    int unsigned seed = $get_initial_random_seed();
    has_single_requests = $get_initial_random_seed() % 3 == 0;
    env.forwarded_down.has_single_requests = has_single_requests;
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++)
      make_one_wait(busy_exit_e'((seed * EPISODES + i) % WAYS));
  endtask

  // Access that the PHY refuses never appears on the wires, so only accesses
  // that actually preceded a message count
  local task make_one_wait(busy_exit_e way);
    int unsigned earlier = times_waited(way);
    int unsigned tries;
    do begin
      move_beside_accesses(way);
      tries++;
    end while (has_message(way) && times_waited(way) == earlier &&
               tries < TRIES_MOST);
    exits.sample(way, times_waited(way) > earlier);
    `uvm_info("time_waited_summary", $sformatf("%s after %0d tries, %0d times", way.name(),
                                  tries, times_waited(way) - earlier), UVM_LOW)
    if (has_message(way) && times_waited(way) == earlier)
      `uvm_error("message_waits", $sformatf(
          "expected a message for %s that waits behind an access, actual none in %0d",
          way.name(), tries))
  endtask

  local function bit has_message(busy_exit_e way);
    return !(way inside {BusyExitLocalL1, BusyExitLocalL2});
  endfunction

  local function int unsigned times_waited(busy_exit_e way);
    case (way)
      BusyExitLocalLinkReset, BusyExitRemoteLinkReset:
        return waits.count(SidebandMsgLinkMgmtRdiReqLinkReset,
                           SidebandMsgLinkMgmtRdiRspLinkReset);
      BusyExitLocalDisabled, BusyExitRemoteDisabled:
        return waits.count(SidebandMsgLinkMgmtRdiReqDisable, SidebandMsgLinkMgmtRdiRspDisable);
      BusyExitLocalLinkError, BusyExitRemoteLinkError:
        return waits.count(SidebandMsgLinkMgmtRdiReqLinkError,
                           SidebandMsgLinkMgmtRdiRspLinkError);
      default: return waits.count(SidebandMsgLinkMgmtRdiRspPmnak,
                                  SidebandMsgLinkMgmtRdiRspPmnak);
    endcase
  endfunction

  local task move_beside_accesses(busy_exit_e way);
    `uvm_info("link_error_episode", way.name(), UVM_LOW)
    is_busy = 1;
    fork
      while (is_busy) begin
        use_registers(env.adapter_messages.bus.sequencer);
        if (is_link_down(rdi_vif.pl_state_sts)) wait (!has_stale_packets);
      end
      while (is_busy) begin
        wait (env.remote.status.state inside {StateLinkInit, StateActive} || !is_busy);
        if (is_busy) use_registers(env.sideband.sequencer);
      end
      begin
        #($urandom_range(PAUSE_NS_MOST) * 1ns);
        watch.start_over();
        has_stale_packets = 1;
        make_move(way);
        bring_up_link();
        wait (env.remote.status.state == StateActive);
        is_busy = 0;
      end
    join
    exchange_data();
  endtask

  local task make_move(busy_exit_e way);
    case (way)
      BusyExitLocalLinkReset: start_request_of(RequestLinkReset, StatusLinkReset);
      BusyExitLocalDisabled:  start_request_of(RequestDisabled, StatusDisabled);
      BusyExitLocalLinkError: take_link_down();
      BusyExitLocalL1:        start_request_of(RequestL1, StatusActivePmnak);
      BusyExitLocalL2:        start_request_of(RequestL2, StatusActivePmnak);
      BusyExitRemoteLinkReset:
        follow(SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiRspLinkReset,
               StatusLinkReset);
      BusyExitRemoteDisabled:
        follow(SidebandMsgLinkMgmtRdiReqDisable, SidebandMsgLinkMgmtRdiRspDisable,
               StatusDisabled);
      BusyExitRemoteLinkError:
        follow(SidebandMsgLinkMgmtRdiReqLinkError, SidebandMsgLinkMgmtRdiRspLinkError,
               StatusLinkError);
      BusyExitRemoteL1: refuse(SidebandMsgLinkMgmtRdiReqL1);
      default:          refuse(SidebandMsgLinkMgmtRdiReqL2);
    endcase
    if (way inside {BusyExitLocalL1, BusyExitLocalL2, BusyExitRemoteL1, BusyExitRemoteL2}) begin
      has_stale_packets = 0;
      return;
    end

    // Remote's Adapter sends no further requests once its link has ended
    wait (env.remote.status.state inside {StateTrainError, StateReset});
    env.sideband.sequencer.release_all();
    wait (env.remote.status.state == StateReset);

    // PHY refuses the remaining packets of the old link. The local Adapter
    // resets its credit counters once RDI is in Reset, and sends register
    // requests again from there on
    #(REFUSALS_OVER);
    fork
      begin
        wait (rdi_vif.pl_state_sts === StatusReset);
        #(REST);

        // Refusal that arrived in Reset returned a credit of the old link
        env.adapter_messages.bus.sequencer.release_all();
        has_stale_packets = 0;
      end
    join_none
  endtask

  local task start_request_of(state_request_e goal, state_status_e wanted);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = goal;
    change.start(env.adapter.sequencer);
    if (change.final_status != wanted)
      `uvm_error("busy_exit_as_requested", $sformatf(
          "expected %s, actual %s", wanted.name(), change.final_status.name()))
  endtask

  local task follow(sideband_msg_e request, sideband_msg_e answer,
                    state_status_e wanted);
    env.remote.request_state(request);
    wait_for_answer(answer);
    if (!watch.has_answered(answer) || !watch.has_shown_state(wanted))
      `uvm_error("busy_exit_followed", $sformatf(
          "expected %s and %s, actual response 0b%0b, shown 0b%0b", answer.name(),
          wanted.name(), watch.has_answered(answer),
          watch.has_shown_state(wanted)))
  endtask

  local task refuse(sideband_msg_e request);
    env.remote.request_state(request);
    wait_for_answer(SidebandMsgLinkMgmtRdiRspPmnak);
    if (!watch.has_answered(SidebandMsgLinkMgmtRdiRspPmnak) || watch.has_left_active())
      `uvm_error("busy_sleep_refused", $sformatf(
          "expected Rsp.PMNAK and a link that stays, actual sent 0b%0b, left 0b%0b",
          watch.has_answered(SidebandMsgLinkMgmtRdiRspPmnak),
          watch.has_left_active()))
  endtask

  // Design may show the state shortly before or after its response
  local task wait_for_answer(sideband_msg_e answer);
    fork
      begin
        fork
          while (!watch.has_answered(answer)) @(control_vif.cb);
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
    #(REST);
  endtask

  local task use_registers(sideband_sequencer sequencer);
    sideband_register_sequence access =
        sideband_register_sequence::type_id::create("access");
    if (!access.randomize() with {
          accesses inside {[1:(has_single_requests ? 1 : ACCESSES_MOST)]};})
      `uvm_fatal("randomize_failed", "accesses")
    access.start(sequencer);
    bursts_done++;
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("busy_exits", $sformatf("%0d bursts of accesses beside them",
                                      bursts_done), UVM_LOW)
  endfunction
endclass
