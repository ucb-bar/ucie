class exit_watch extends uvm_component;
  uvm_analysis_imp_event #(layer_event, exit_watch) event_imp;
  uvm_analysis_imp_packet #(sideband_packet, exit_watch) packet_imp;

  local bit has_shown[logic [3:0]];
  local bit has_sent_message[sideband_msg_e];
  local bit has_received[sideband_msg_e];

  // Time of the first occurrence of each state and message
  local realtime shown_at[logic [3:0]];
  local realtime message_receive_time[sideband_msg_e];
  local realtime message_send_time[sideband_msg_e];

  `uvm_component_utils(exit_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
    packet_imp = new("packet_imp", this);
  endfunction

  function void start_over();
    has_shown.delete();
    has_sent_message.delete();
    has_received.delete();
    shown_at.delete();
    message_receive_time.delete();
    message_send_time.delete();
  endfunction

  function bit has_shown_state(state_status_e status);
    return has_shown.exists(status);
  endfunction

  function bit was_asked(sideband_msg_e request);
    return has_received.exists(request);
  endfunction

  // 1 if the complete request had arrived when the design first showed that
  // state
  function bit was_requested_before(sideband_msg_e request,
                                state_status_e status);
    return has_shown.exists(status) && has_received.exists(request) &&
           message_receive_time[request] <= shown_at[status];
  endfunction

  function bit has_answered(sideband_msg_e answer);
    return has_sent_message.exists(answer);
  endfunction

  // 1 if the design's complete message was sent before the remote's message
  // arrived
  function bit was_sent_before(sideband_msg_e local_side,
                               sideband_msg_e other);
    return has_sent_message.exists(local_side) &&
           (!has_received.exists(other) ||
               message_send_time[local_side] < message_receive_time[other]);
  endfunction

  function realtime time_shown(state_status_e status);
    return shown_at.exists(status) ? shown_at[status] : 0;
  endfunction

  function bit has_left_active();
    return has_shown.size() != 0;
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind != LayerEventStatusChanged) return;
    if (!has_shown.exists(t.now.pl_state_sts))
      shown_at[t.now.pl_state_sts] = $realtime;
    has_shown[t.now.pl_state_sts] = 1;
  endfunction

  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionToRemote) begin
      if (!has_sent_message.exists(t.message)) message_send_time[t.message] = $realtime;
      has_sent_message[t.message] = 1;
    end else begin
      if (!has_received.exists(t.message)) message_receive_time[t.message] = $realtime;
      has_received[t.message] = 1;
    end
  endfunction
endclass

// Remote's Adapter ends the link with LinkReset, Disabled or LinkError, and
// in some cases the local one requests the same simultaneously. The design has
// to respond and show the same state. A request for a power state is refused,
// and the link stays up. The same three states can be requested at the end of a
// Retrain, where the remote's Adapter requests one of them instead of Active
class remote_exit_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 8;
  localparam int unsigned PAUSE_NS_MOST = 600;
  localparam int unsigned BOTH_PERCENT = 30;
  localparam int unsigned RETRAIN_PERCENT = 40;

  typedef enum int {
    RemoteExitLinkReset, RemoteExitDisabled, RemoteExitLinkError, RemoteExitRefusedL1,
        RemoteExitRefusedL2
  } remote_exit_e;

  typedef struct {
    sideband_msg_e request;
    sideband_msg_e answer;
    state_status_e     status;
    state_request_e    local_request;
  } exit_s;

  local exit_watch watch;

  `uvm_component_utils(remote_exit_test)

  covergroup exits with function sample(remote_exit_e way, bit is_requested_by_both,
                                        bit is_in_retrain);
    option.per_instance = 1;
    option.comment = "RDI-SM-01, states that the remote requests";
    asked: coverpoint way;
    by_both: coverpoint is_requested_by_both;
    from_retrain: coverpoint is_in_retrain;
    in_state: cross asked, from_retrain {
      // Power states are entered only from Active
      ignore_bins sleeps = binsof(asked) intersect {RemoteExitRefusedL1, RemoteExitRefusedL2} &&
                           binsof(from_retrain) intersect {1};
    }
    both: cross asked, by_both {
      // Local Adapter supports no power state to request at the same time
      ignore_bins sleeps = binsof(asked) intersect {RemoteExitRefusedL1, RemoteExitRefusedL2} &&
                           binsof(by_both) intersect {1};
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
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EPISODES) begin
      remote_exit_e way;
      if (!std::randomize(way))
        `uvm_fatal("randomize_failed", "no legal value of way")
      #($urandom_range(PAUSE_NS_MOST) * 1ns);
      if (way inside {RemoteExitRefusedL1, RemoteExitRefusedL2}) request_sleep(way);
      else if (happens(RETRAIN_PERCENT)) end_retrain_from_remote(way);
      else end_link_from_remote(way, happens(BOTH_PERCENT));
      bring_up_link();
      exchange_data();
    end
  endtask

  local function exit_s describe(remote_exit_e way);
    case (way)
      RemoteExitLinkReset: return '{SidebandMsgLinkMgmtRdiReqLinkReset,
                             SidebandMsgLinkMgmtRdiRspLinkReset,
                             StatusLinkReset, RequestLinkReset};
      RemoteExitDisabled:  return '{SidebandMsgLinkMgmtRdiReqDisable,
                                    SidebandMsgLinkMgmtRdiRspDisable,
                             StatusDisabled, RequestDisabled};
      RemoteExitLinkError: return '{SidebandMsgLinkMgmtRdiReqLinkError,
                             SidebandMsgLinkMgmtRdiRspLinkError,
                             StatusLinkError, RequestActive};
      RemoteExitRefusedL1:   return '{SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiRspPmnak,
                             StatusActive, RequestActive};
      default:      return '{SidebandMsgLinkMgmtRdiReqL2, SidebandMsgLinkMgmtRdiRspPmnak,
                             StatusActive, RequestActive};
    endcase
  endfunction

  local task end_link_from_remote(remote_exit_e way, bit is_requested_by_both);
    exit_s wanted = describe(way);
    announce(way, is_requested_by_both);
    fork
      env.remote.request_state(wanted.request);
      if (is_requested_by_both) leave_too(way);
    join
    wait_in_time(wanted);
    if (!watch.has_shown_state(wanted.status))
      `uvm_error("remote_exit_followed", $sformatf(
          "expected %s on RDI, actual never", wanted.status.name()))

    // If the design's own request was first, the remote may have none left to
    // send
    if (watch.was_asked(wanted.request) || !is_requested_by_both)
      if (!watch.has_answered(wanted.answer))
        `uvm_error("remote_exit_answered", $sformatf(
            "expected %s, actual none", wanted.answer.name()))
    wait (env.remote.status.state == StateReset);
  endtask

  local task end_retrain_from_remote(remote_exit_e way);
    exit_s wanted = describe(way);
    env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    env.remote.rdi.wanted_after_training = wanted.request;
    wait (env.remote.status.state inside {StateLinkInit, StateReset});
    announce(way, 0, 1);
    wait_in_time(wanted);
    if (!watch.has_shown_state(wanted.status) ||
        !watch.has_answered(wanted.answer))
      `uvm_error("retrain_exit_followed", $sformatf(
          "expected %s and %s, actual shown 0b%0b, response 0b%0b",
          wanted.status.name(), wanted.answer.name(),
          watch.has_shown_state(wanted.status),
          watch.has_answered(wanted.answer)))
    wait (env.remote.status.state == StateReset);
  endtask

  local task leave_too(remote_exit_e way);
    exit_s wanted = describe(way);
    rdi_state_sequence change;
    if (way == RemoteExitLinkError) begin
      take_link_down();
      return;
    end
    change = rdi_state_sequence::type_id::create("change");
    change.goal = wanted.local_request;
    change.start(env.adapter.sequencer);
  endtask

  // Remote enters LinkError itself after 8 ms without a response. It has
  // completed the old link once it is back in RESET
  local task wait_in_time(exit_s wanted);
    fork
      begin
        fork
          while (!watch.has_shown_state(wanted.status) ||
                 !watch.has_answered(wanted.answer) &&
                 env.remote.status.state != StateReset) @(control_vif.cb);
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
  endtask

  local task request_sleep(remote_exit_e way);
    exit_s wanted = describe(way);
    announce(way, 0);
    env.remote.request_state(wanted.request);
    fork
      begin
        fork
          while (!watch.has_answered(wanted.answer)) @(control_vif.cb);
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
    if (!watch.has_answered(wanted.answer) || watch.has_left_active())
      `uvm_error("remote_sleep_refused", $sformatf(
          "expected %s and a link that stays, actual sent 0b%0b, left Active 0b%0b",
          wanted.answer.name(), watch.has_answered(wanted.answer),
          watch.has_left_active()))
  endtask

  local task announce(remote_exit_e way, bit is_requested_by_both, bit is_in_retrain = 0);
    `uvm_info("remote_exit", $sformatf(
        "%s, by both 0b%0b, from Retrain 0b%0b", way.name(), is_requested_by_both,
        is_in_retrain), UVM_LOW)
    exits.sample(way, is_requested_by_both, is_in_retrain);
    watch.start_over();
  endtask
endclass
