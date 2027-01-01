// Local Adapter requests LinkError while its request for another state
// still waits for the remote's response. That response arrives directly before
// the request for LinkError reaches the remote, crosses it, or never arrives.
// LinkError has priority over each other state, so RDI has to enter it without
// the response, which local_error_on_rdi checks, and the link comes up again
class linkerror_while_asking_test extends link_up_test;
  localparam int unsigned EPISODES = 8;
  localparam int unsigned PAUSE_NS_MOST = 600;
  localparam int unsigned RELEASE_NS_MOST = 400;

  typedef enum int {PendingReqLinkReset, PendingReqDisabled, PendingReqActive} pending_req_e;
  typedef enum int {RespBeforeLinkError, RespAfterLinkError, RespNever} resp_order_e;

  local exit_watch watch;

  `uvm_component_utils(linkerror_while_asking_test)

  covergroup meetings with function sample(pending_req_e request,
                                           resp_order_e answer);
    option.per_instance = 1;
    option.comment = "LinkError of the local Adapter while a request of the design waits";
    asked: coverpoint request;
    answered: coverpoint answer;
    both: cross asked, answered;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    meetings = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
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
    int unsigned turn = $get_initial_random_seed();
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      meet(pending_req_e'((turn + i) % 3), resp_order_e'((turn + i) / 3 % 3));
      bring_up_link();
      exchange_data();
    end
  endtask

  local task meet(pending_req_e way, resp_order_e answer);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    sideband_msg_e request;
    case (way)
      PendingReqLinkReset: begin
        change.goal = RequestLinkReset;
        request = SidebandMsgLinkMgmtRdiReqLinkReset;
      end
      PendingReqDisabled: begin
        change.goal = RequestDisabled;
        request = SidebandMsgLinkMgmtRdiReqDisable;
      end
      default: begin
        change.goal = RequestActive;
        request = SidebandMsgLinkMgmtRdiReqActive;
        end_link();
      end
    endcase
    meetings.sample(way, answer);
    `uvm_info("simultaneous_requests", $sformatf("%s with %s", way.name(), answer.name()),
              UVM_LOW)
    env.remote.rdi.holds_exit_answer = way != PendingReqActive;
    env.remote.rdi.holds_answers = way == PendingReqActive;
    watch.start_over();
    fork
      begin
        fork
          change.start(env.adapter.sequencer);
          begin
            wait_for_request(request);
            #($urandom_range(PAUSE_NS_MOST) * 1ns);
            break_in(way, answer);
          end
        join
      end
    join
    wait (env.remote.status.state == StateReset);
    release_responses();
  endtask

  local task wait_for_request(sideband_msg_e request);
    while (!watch.has_answered(request)) @(control_vif.cb);
  endtask

  local task break_in(pending_req_e way, resp_order_e answer);
    if (rdi_vif.pl_state_sts === StatusLinkError)
      `uvm_error("req_still_pending",
                 "expected a request without a response, actual LinkError")
    if (answer == RespBeforeLinkError) begin
      release_responses();
      #($urandom_range(RELEASE_NS_MOST / 4) * 1ns);
    end
    fork
      take_link_down();
      if (answer == RespAfterLinkError) begin
        #($urandom_range(RELEASE_NS_MOST) * 1ns);
        release_responses();
      end
    join
  endtask

  local function void release_responses();
    env.remote.rdi.holds_exit_answer = 0;
    env.remote.rdi.holds_answers = 0;
  endfunction
endclass
