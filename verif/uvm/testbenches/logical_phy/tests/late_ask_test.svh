// Remote starts a training, and the local Adapter requests Active while it
// runs. "RDI status is Reset and there is a NOP to Active transition on the
// state request" is a trigger, and RDI shows Reset during the whole training.
// So the design is the initiator from then on. The training fails, with or
// without retries, and RDI reports only the last failure.
// training_retry_checker checks both, and that the number of retries matches
// the register
class late_ask_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned RETRIES_MOST = 3;
  localparam int unsigned PAUSE_NS_MOST = 1500;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  typedef enum int {LateReqSbInit, LateReqMbInit, LateReqMbTrain, LateReqLinkInit} late_req_state_e;

  local event asks;

  `uvm_component_utils(late_ask_test)

  covergroup late_asks with function sample(late_req_state_e place, int unsigned amount,
                                            bit is_last);
    option.per_instance = 1;
    option.comment = "the local Adapter sends its request in a training of the remote that fails";
    asked: coverpoint place;
    retries: coverpoint amount {
      bins none = {0};
      bins some = {[1:RETRIES_MOST]};
    }
    in_last_try: coverpoint is_last iff (amount > 0);
    both: cross asked, retries;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    late_asks = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.remote.starts_training = 0;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.training_retries.judges_silence = 1;
    super.run_stimulus();
    for (int unsigned i = 0; i < 8; i++)
      run_episode(late_req_state_e'(i % 4), i < 4 ? 0 : $urandom_range(RETRIES_MOST, 1));
  endtask

  local task run_episode(late_req_state_e place, int unsigned amount);
    int unsigned due_before = env.training_retries.escalations_due;
    int unsigned requests_in_state = $urandom_range(amount);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = RequestLinkReset;
    change.start(env.adapter.sequencer);
    wait (env.remote.status.state == StateReset);
    leave_to_reset();
    control_vif.retry_amount = amount;
    `uvm_info("link_error_episode", $sformatf("%s, %0d retries, request in try %0d",
                                   place.name(), amount, requests_in_state), UVM_LOW)
    late_asks.sample(place, amount, requests_in_state == amount);
    cfg.remote.starts_training = 1;
    fork
      for (int unsigned i = 0; i <= amount; i++) begin
        wait (control_vif.link_state === SBINIT_CODE);

        // Remote starts one training, and the design has to continue on its
        // own
        cfg.remote.starts_training = 0;
        fail_in(i == requests_in_state ? place : late_req_state_e'($urandom_range(2)),
                i == requests_in_state);
      end
      begin
        @(asks);
        bring_up_link();
      end
    join
    if (env.training_retries.escalations_due != due_before + 1)
      `uvm_error("late_req_reported", $sformatf(
          "expected one LinkError for the last failure, actual %0d",
          env.training_retries.escalations_due - due_before))
    exchange_data();
  endtask

  local function training_state_e draw_state(late_req_state_e place);
    case (place)
      LateReqSbInit: return StateSbInit;
      LateReqMbInit: return training_state_e'(
          $urandom_range(32'(StateMbInitRepairMb), 32'(StateMbInitParam)));
      LateReqMbTrain: return training_state_e'(
          $urandom_range(32'(StateMbTrainLinkSpeed), 32'(StateMbTrainValVref)));
      default: return StateLinkInit;
    endcase
  endfunction

  local task fail_in(late_req_state_e place, bit is_requested_now);
    training_state_e state = draw_state(place);

    // Otherwise the link could be up before the training fails
    env.remote.rdi.holds_active_request = 1;
    wait (env.remote.status.state == state);
    if (is_requested_now) begin
      -> asks;
      wait (rdi_vif.lp_state_req === RequestActive);
      @(control_vif.cb);
    end
    #($urandom_range(PAUSE_NS_MOST) * 1ns);

    // Remote leaves SBINIT without a message. If it returned on the
    // design's pattern, the design would never detect this failure
    env.remote.hold_in_reset(1);
    -> env.remote.messages.spoiler.abandons_training;
    wait (control_vif.link_state === TRAINERROR_CODE ||
          control_vif.link_state === ACTIVE_CODE);
    if (control_vif.link_state === ACTIVE_CODE)
      `uvm_error("late_req_fails_training", "expected a failed training, actual Active")
    env.remote.rdi.holds_active_request = 0;
    wait (control_vif.link_state !== TRAINERROR_CODE);

    // Remote must not take the design's old pattern as the one of the next
    // training
    #(control_vif.reset_minimum * logical_phy_config::CLOCK_PERIOD / 2);
    env.remote.messages.forget_received();
    env.remote.hold_in_reset(0);
  endtask
endclass
