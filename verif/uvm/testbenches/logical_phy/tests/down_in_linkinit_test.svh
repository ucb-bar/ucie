// RDI is still in Reset, in LINKINIT or shortly before it, when the remote's
// Adapter requests LinkReset or Disabled, "OR when requested by remote Link
// partner". The remote's PHY ends the link at about the same time. RDI has to
// enter the requested state regardless. LinkError in place of that state
// requires a separate request, so it is accepted only if {TRAINERROR Entry req}
// arrived before RDI showed it. In some episodes the remote waits for the state
// before it ends the link, and only the requested state is accepted there
class down_in_linkinit_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 16;

  // Time between the remote's two requests. The design is in RESET shortly
  // after it has responded to {TRAINERROR Entry req}
  localparam int unsigned PAUSE_NS_MOST = 300;
  localparam int unsigned OVERTAKEN_NS_MOST = 100;

  local exit_watch watch;
  local bit is_followed;
  local bit is_up;

  `uvm_component_utils(down_in_linkinit_test)

  covergroup downs with function sample(bit is_disabled, bit asks_for_active,
                                        bit is_answered, bit waits_for_it);
    option.per_instance = 1;
    option.comment = "RDI-SM-01, the remote ends a link that breaks in Reset";
    requested_rates: coverpoint is_disabled;
    our_adapter: coverpoint asks_for_active;
    answer_left: coverpoint is_answered;
    all: cross requested_rates, our_adapter, answer_left;
    wait_limit: coverpoint waits_for_it;
    waited: cross requested_rates, our_adapter, wait_limit;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    downs = new();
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
    for (int unsigned i = 0; i < EPISODES; i++)
      break_link(i[0], i[1], i[2], i[3]);
  endtask

  local task break_link(bit is_disabled, bit asks_for_active, bit sends_first_request,
                        bit waits_without_limit);
    sideband_msg_e request, answer;
    state_status_e wanted;
    bit waits_for_it = sends_first_request && waits_without_limit;
    is_followed = 0;
    is_up = 0;
    if (is_disabled)
      {request, answer, wanted} = {SidebandMsgLinkMgmtRdiReqDisable,
                                   SidebandMsgLinkMgmtRdiRspDisable, StatusDisabled};
    else {request, answer, wanted} = {SidebandMsgLinkMgmtRdiReqLinkReset,
                                      SidebandMsgLinkMgmtRdiRspLinkReset,
                                      StatusLinkReset};
    end_link();
    leave_to_reset();
    if (sends_first_request) env.remote.rdi.wanted_after_training = request;
    watch.start_over();
    start_training();
    fork
      begin
        if (!asks_for_active) wait (is_followed);
        bring_up_link();
        is_up = 1;
      end
    join_none
    if (sends_first_request) begin
      while (!watch.was_asked(request)) @(control_vif.cb);
      if (waits_for_it) begin
        wait_for_state(wanted);
        judge(watch.has_shown_state(wanted), wanted, request);
      end
      #($urandom_range(PAUSE_NS_MOST) * 1ns);
      -> env.remote.messages.spoiler.abandons_training;
    end else begin
      // Remote's own request for Active would be sent in LINKINIT
      wait (env.remote.status.state == StateMbTrainLinkSpeed);
      #($urandom_range(PAUSE_NS_MOST) * 1ns);
      -> env.remote.messages.spoiler.abandons_training;
      #($urandom_range(OVERTAKEN_NS_MOST) * 1ns);
      env.remote.messages.send(request);
    end
    wait (env.remote.status.state == StateReset);
    wait_for_state(wanted);
    downs.sample(is_disabled, asks_for_active, watch.has_answered(answer),
                 waits_for_it);
    `uvm_info("link_down_request_in_linkinit", $sformatf(
        {"%s, Active 0b%0b, requests first 0b%0b, waits 0b%0b, received 0b%0b, response 0b%0b, ",
         "shown 0b%0b, %s"}, wanted.name(), asks_for_active, sends_first_request,
        waits_for_it, watch.was_asked(request),
        watch.has_answered(answer), watch.has_shown_state(wanted),
        watch.has_shown_state(StatusLinkError) ? "LinkError" : "no error"),
        UVM_LOW)
    if (!waits_for_it) judge(is_followed_by(wanted), wanted, request);
    is_followed = 1;
    wait (is_up);
    exchange_data();
  endtask

  local function void judge(bit is_right, state_status_e wanted,
                             sideband_msg_e request);
    if (!is_right)
      `uvm_error("link_down_request_in_linkinit_followed", $sformatf(
          "expected %s on RDI after %s, actual never", wanted.name(),
          request.name()))
  endfunction

  local function bit is_followed_by(state_status_e wanted);
    return watch.has_shown_state(wanted) ||
           watch.was_requested_before(SidebandMsgTrainErrorEntryReq, StatusLinkError);
  endfunction

  local task wait_for_state(state_status_e wanted);
    fork
      begin
        fork
          while (!is_followed_by(wanted)) @(control_vif.cb);
          #(cfg.state_timeout / 4 * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
  endtask
endclass
