// Remote responds to the design's RDI requests with undefined MsgInfo,
// before the valid response or instead of it, and its own requests have values
// in their reserved MsgInfo. The design has to wait for the valid response and
// to accept the requests
class undefined_answer_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 6;
  localparam int unsigned ANSWERS_MOST = 3;
  localparam int unsigned GAP_NS_LEAST = 1000;
  localparam int unsigned GAP_NS_MOST = 3000;

  // State times out, and the end is reported after that
  localparam realtime TIME_TO_GIVE_UP = 40us;

  typedef enum int {
      UndefinedInfoLocalRetrain, UndefinedInfoLocalLinkReset, UndefinedInfoLocalDisabled,
          UndefinedInfoLocalSleep, UndefinedInfoLocalLinkError, UndefinedInfoRemoteRetrain,
      UndefinedInfoRemoteLinkReset, UndefinedInfoRemoteDisabled} undefined_info_case_e;
  localparam int unsigned WAYS = 8;

  local virtual rdi_if rdi_vif;
  local remote_rdi_partner partner;

  `uvm_component_utils(undefined_answer_test)

  covergroup ways with function sample(undefined_info_case_e way, int unsigned answers);
    option.per_instance = 1;
    option.comment = "responses and requests on RDI with undefined or reserved MsgInfo";
    asked: coverpoint way;
    amount: coverpoint answers {bins amounts[] = {[1:ANSWERS_MOST]};}
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ways = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual task run_stimulus();
    int unsigned seed = $get_initial_random_seed();

    // Remote does this on purpose. The shared rule for responses recognizes
    // neither such a request nor such a response, so this test has a separate
    // one
    expected_fault_catcher::allow("sideband_packet_message_info_legal",
                               "*actual ?LinkMgmt?RDI?");
    expected_fault_catcher::allow("sideband_link_response_has_request",
                               "*actual ?LinkMgmt?RDI?Rsp?");
    env.true_answers.judges_local_answers = 1;
    partner = env.remote.rdi;
    partner.fills_reserved_info = 1;
    draw_answers();
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      draw_answers();
      try_way(undefined_info_case_e'((seed * EPISODES + i) % WAYS));
      bring_up_link();
      wait_for_remote();
      exchange_data();
    end
    end_link();
    drop_true_answer();
  endtask

  local function void draw_answers();
    partner.undefined_answers = $urandom_range(ANSWERS_MOST, 1);
    partner.undefined_answer_gap =
        $urandom_range(GAP_NS_MOST, GAP_NS_LEAST) * 1ns;
  endfunction

  local task wait_for_remote();
    wait (env.remote.status.state == StateActive);
    env.adapter_messages.partner.wait_for_active();
  endtask

  local task try_way(undefined_info_case_e way);
    `uvm_info("link_error_episode", $sformatf("%s, %0d undefined responses", way.name(),
                                   partner.undefined_answers), UVM_LOW)
    ways.sample(way, partner.undefined_answers);
    case (way)
      UndefinedInfoLocalRetrain:   start_request_of(RequestRetrain);
      UndefinedInfoLocalLinkReset: start_request_of(RequestLinkReset);
      UndefinedInfoLocalDisabled:  start_request_of(RequestDisabled);
      UndefinedInfoLocalSleep:     start_request_of($urandom_range(1) ? RequestL1 : RequestL2);
      UndefinedInfoLocalLinkError: end_link();
      UndefinedInfoRemoteRetrain:  begin
        env.remote.request_retrain();
        wait (rdi_vif.pl_state_sts === StatusRetrain);
      end
      UndefinedInfoRemoteLinkReset: begin
        env.remote.request_state(SidebandMsgLinkMgmtRdiReqLinkReset);
        wait (rdi_vif.pl_state_sts === StatusLinkReset);
      end
      default: begin
        env.remote.request_state(SidebandMsgLinkMgmtRdiReqDisable);
        wait (rdi_vif.pl_state_sts === StatusDisabled);
      end
    endcase
  endtask

  local task start_request_of(state_request_e goal);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = goal;
    change.start(env.adapter.sequencer);
  endtask

  protected virtual function void restore_remote_lanes();
    super.restore_remote_lanes();
    partner.suppresses_true_answer = 0;
    partner.undefined_answers = 0;
  endfunction

  // Active gets only undefined responses, so the training has to time out
  local task drop_true_answer();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    draw_answers();
    partner.suppresses_true_answer = 1;
    active.goal = RequestActive;
    fork
      active.start(env.adapter.sequencer);
    join_none
    wait (env.remote.status.state == StateLinkInit);
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError ||
                rdi_vif.pl_state_sts === StatusActive);
          #(TIME_TO_GIVE_UP);
        join_any
        disable fork;
      end
    join
    if (rdi_vif.pl_state_sts !== StatusLinkError)
      `uvm_error("unanswered_ends", $sformatf(
          "expected LinkError without a true response for Active, actual %0h",
          rdi_vif.pl_state_sts))
  endtask
endclass
