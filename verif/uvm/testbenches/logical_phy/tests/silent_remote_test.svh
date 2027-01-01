// Design trains without a responding remote, for as long as the spec
// requires. The remote stays silent for the whole time limit, or it wakes up
// while the design holds its sideband low, or in the second interval of the
// pattern
class silent_remote_test extends link_up_test;
  // Two intervals of the pattern and the silence between them fit into this
  // time
  localparam int unsigned LONG_TIMEOUT = 2200000;
  localparam int unsigned WAYS = 3;

  // Two trainings and the RESET between them
  localparam realtime LONGEST_RUN = 15ms;
  localparam logic [3:0] SBINIT_CODE = 1;

  typedef enum int {RemoteWakeUpNever, RemoteWakeUpDuringPause,
      RemoteWakeUpDuringSecondPattern} remote_wake_up_e;

  `uvm_component_utils(silent_remote_test)

  covergroup wake_ups with function sample(remote_wake_up_e way);
    option.per_instance = 1;
    option.comment = "LTSM-12, when a silent remote wakes up";
    when_awake: coverpoint way;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    wake_ups = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = LONG_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(LONGEST_RUN);
  endfunction

  // Three consecutive seeds cover each case once
  virtual task run_stimulus();
    int unsigned seed = $get_initial_random_seed();
    remote_wake_up_e way = remote_wake_up_e'(seed % WAYS);
    testbench_clock_vif.apply_reset();
    train_alone(way);
    bring_up_link();
    exchange_data();
  endtask

  local task train_alone(remote_wake_up_e way);
    `uvm_info("single_side_request", way.name(), UVM_LOW)
    wake_ups.sample(way);
    env.remote.hold_in_reset(1);
    start_training();
    wait (control_vif.link_state === SBINIT_CODE);
    case (way)
      RemoteWakeUpNever:       wait (control_vif.link_state !== SBINIT_CODE);
      RemoteWakeUpDuringPause: #($urandom_range(1900, 1100) * 1us);
      default:                 #($urandom_range(2500, 2100) * 1us);
    endcase
    env.remote.hold_in_reset(0);
  endtask
endclass
