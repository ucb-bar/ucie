// Local Adapter uses the states of RDI that carry no data, without
// returning to Active in between. LinkReset and Disabled are entered from Reset
// and from Retrain too, Disabled from LinkReset, and LinkError from each. After
// each sequence the link has to come up and carry data
class quiet_state_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned WALKS = 8;
  localparam int unsigned LINKERROR_PERCENT = 40;
  localparam int unsigned DISABLED_PERCENT = 50;

  // Retrain has to end before the link leaves it, which takes several
  // training states
  localparam int unsigned LONGEST_CHANGE = 4 * SHORT_TIMEOUT;

  local exit_watch watch;

  typedef enum int {TrainErrorOriginReset, TrainErrorOriginPhyRetrain,
      TrainErrorOriginActive} trainerror_origin_e;

  `uvm_component_utils(quiet_state_test)

  covergroup walks with function sample(trainerror_origin_e start, state_status_e first,
                                        bit moves_on, bit has_error);
    option.per_instance = 1;
    option.comment = "RDI-SM-02, states of RDI without data";
    from: coverpoint start;
    entered: coverpoint first {bins states[] = {StatusLinkReset,
                                                StatusDisabled};}
    second: coverpoint moves_on;
    error: coverpoint has_error;
    ways: cross from, entered;
    steps: cross entered, second {
      // Disabled only leads to Reset and LinkError
      ignore_bins ends = binsof(entered) intersect {StatusDisabled} &&
                         binsof(second) intersect {1};
    }
    errors: cross entered, error;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    walks = new();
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

  // Before any side starts a training, Reset is independent of the remote
  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    walk(TrainErrorOriginReset);
    bring_up_link();
    exchange_data();
    repeat (WALKS) begin
      trainerror_origin_e start = $urandom_range(1) ? TrainErrorOriginPhyRetrain :
          TrainErrorOriginActive;
      if (start == TrainErrorOriginPhyRetrain) change_to(RequestRetrain, StatusRetrain);
      walk(start);
      wait (env.remote.status.state == StateReset);
      bring_up_link();
      exchange_data();
    end
  endtask

  local task walk(trainerror_origin_e start);
    bit starts_disabled = happens(DISABLED_PERCENT);
    bit moves_on = !starts_disabled && happens(DISABLED_PERCENT);
    bit has_error = happens(LINKERROR_PERCENT);
    `uvm_info("training_walk", $sformatf("%s, Disabled 0b%0b, from LinkReset 0b%0b, %s",
        start.name(), starts_disabled, moves_on,
        has_error ? "then LinkError" : "no LinkError"), UVM_LOW)
    walks.sample(start, starts_disabled ? StatusDisabled : StatusLinkReset,
                 moves_on, has_error);
    if (starts_disabled) change_to(RequestDisabled, StatusDisabled);
    else change_to(RequestLinkReset, StatusLinkReset);
    if (moves_on) change_to(RequestDisabled, StatusDisabled);
    if (has_error) reach_linkerror();
  endtask

  local task change_to(state_request_e goal, state_status_e wanted);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    watch.start_over();
    change.goal = goal;
    fork
      begin
        change.start(env.adapter.sequencer);
        if (change.final_status != wanted)
          `uvm_error("state_as_requested", $sformatf(
              "expected %s, actual %s", wanted.name(),
              change.final_status.name()))
      end
      wait_for_status(wanted);
    join
  endtask

  local task reach_linkerror();
    watch.start_over();
    fork
      take_link_down();
      wait_for_status(StatusLinkError);
    join
  endtask

  local task wait_for_status(state_status_e wanted);
    repeat (LONGEST_CHANGE) begin
      if (watch.has_shown_state(wanted)) return;
      @(control_vif.cb);
    end
    `uvm_fatal("state_in_time", $sformatf("expected %s on RDI, actual never",
                                          wanted.name()))
  endtask
endclass
