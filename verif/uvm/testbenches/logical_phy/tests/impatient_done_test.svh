// Remote writes a register in SBINIT with data that has the bits of {SBINIT
// done req} or {SBINIT done resp}, and doesn't tolerate the design's reaction
// to it. With the data of {SBINIT done resp} the remote is still in SBINIT when
// the design's first request of MBINIT arrives. The remote treats this as an
// error and enters TRAINERROR, or sends no response until its timeout. With the
// data of {SBINIT done req} the design's response precedes the remote's
// request. The remote accepts only a later response and waits for it until its
// timeout. The link has to come up again, by a retry of the design, a Start or
// the local Adapter
class impatient_done_test extends early_done_data_test;
  localparam int unsigned RETRIES = 2;
  localparam realtime LONGEST_REQUEST = 2us;

  // Until both sides are out of that training, and until the link is up again
  localparam realtime LONGEST_END = 200us;
  localparam realtime LONGEST_WAY_UP = 1ms;

  // RDI reports a failure within this time
  localparam realtime TIME_TO_TELL = 1us;

  typedef enum int {RemoteTimesOut, RemoteNeverResponds, RemoteDiscardsResp} remote_behavior_e;

  local early_answer_watch answers;
  local realtime up_at;

  `uvm_component_utils(impatient_done_test)

  covergroup endings with function sample(remote_behavior_e kind, bit has_retries,
                                          bit has_start);
    option.per_instance = 1;
    option.comment = "how a remote ends a training in which the design is further";
    remote: coverpoint kind;
    retries: coverpoint has_retries;
    start: coverpoint has_start;
    all: cross remote, retries, start;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    endings = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    answers = early_answer_watch::type_id::create("answers", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.packet_port.connect(answers.analysis_export);
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    for (int unsigned i = 0; i < 4; i++) begin
      remote_behavior_e kind = kind.first();
      do begin
        run_episode(kind, i[0] ? RETRIES : 0, i[1]);
        kind = kind.next();
      end while (kind != kind.first());
    end
  endtask

  local task run_episode(remote_behavior_e kind, int unsigned retries, bit has_start);
    realtime written_at;
    realtime ended_at;
    bit is_answer = kind != RemoteDiscardsResp;
    int unsigned retries_before = env.training_retries.retries;
    answers.expect_message(SidebandMsgMbInitParamConfigurationReq);
    control_vif.retry_amount = retries;
    cfg.remote.forgets_early_answers = !is_answer;
    begin_training(is_answer, is_answer, DoneDataExact,
                   is_answer ? 2 * SHORT_TIMEOUT *
                               logical_phy_config::CLOCK_PERIOD : PAUSE);
    written_at = $realtime;
    judge_pause(is_answer, is_answer, DoneDataExact);
    endings.sample(kind, retries != 0, has_start);
    if (kind == RemoteTimesOut) begin
      wait_at_most(LONGEST_REQUEST);
      -> env.remote.messages.spoiler.abandons_training;
    end
    wait (env.remote.status.state == StateReset);
    cfg.remote.done_delay = 0;
    cfg.remote.done_answer_delay = 0;
    cfg.remote.forgets_early_answers = 0;
    fork
      begin
        fork
          wait (control_vif.link_state inside {LINK_IN_TRAINERROR, LINK_IN_RESET});
          #(LONGEST_END);
        join_any
        disable fork;
      end
    join
    `uvm_info("link_error_episode", $sformatf(
        "%s, requested MBINIT 0b%0b, %0d retries%s, the design's state %0d, RDI %0h",
        kind.name(), answers.is_answered, retries,
        has_start ? ", then a Start" : "", control_vif.link_state,
        rdi_vif.pl_state_sts), UVM_LOW)
    if (!(control_vif.link_state inside {LINK_IN_TRAINERROR, LINK_IN_RESET}))
      `uvm_error("training_without_remote_ends", $sformatf(
          "expected the design to leave the training after %0t, actual state %0d", LONGEST_END,
          control_vif.link_state))
    ended_at = $realtime;
    #(TIME_TO_TELL);
    `uvm_info("fault_reported", $sformatf("%0d retries: RDI %0h, pl_trainerror 0b%0b",
        retries, rdi_vif.pl_state_sts, rdi_vif.pl_trainerror), UVM_LOW)
    fork
      begin
        fork
          begin
            if (has_start && retries == 0) begin
              leave_to_reset();
              start_training();
            end
            bring_up_link();
            up_at = $realtime;
            end_episode();
          end
          begin
            #(LONGEST_WAY_UP);
            `uvm_fatal("link_stays_down", $sformatf(
                "expected the link up %0t after %0t, the design's state %0d, RDI %0h",
                LONGEST_WAY_UP, ended_at, control_vif.link_state,
                rdi_vif.pl_state_sts))
          end
        join_any
        disable fork;
      end
    join
    `uvm_info("link_active_again", $sformatf("%s by %s, %0.2f limits after the write",
        kind.name(), env.training_retries.retries > retries_before ? "a retry" :
        has_start ? "a Start" : "the local Adapter",
        came_up_in(written_at)), UVM_LOW)
    control_vif.retry_amount = 0;
  endtask

  local function real came_up_in(realtime since);
    return (up_at - since) /
           (SHORT_TIMEOUT * logical_phy_config::CLOCK_PERIOD);
  endfunction

  local task wait_at_most(realtime limit);
    fork
      begin
        fork
          wait (answers.is_answered);
          #(limit);
        join_any
        disable fork;
      end
    join
  endtask
endclass
