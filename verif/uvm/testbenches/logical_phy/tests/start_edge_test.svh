// Software's Start around the time at which RDI is back in Reset, or directly
// after a Domain Reset. It occurs a few cycles before or after and stays set,
// or it is a pulse that ends shortly after. The remote is silent, so nothing
// else starts a training. training_trigger_checker checks whether the design
// starts one
class start_edge_test extends link_up_test;
  localparam int unsigned EPISODES = 24;
  localparam int CLOCKS_MOST = 8;

  // Measured from the end of the minimum time in RESET. The spec has no value
  localparam realtime LONGEST_START = 1us;

  typedef enum int {StartLengthLevel, StartLengthPulse} start_length_e;

  `uvm_component_utils(start_edge_test)

  covergroup edges with function sample(bit has_reset, start_length_e length,
                                        int clocks);
    option.per_instance = 1;
    option.comment = "a Start close to the beginning of Reset";
    behind_domain_reset: coverpoint has_reset;
    how_long: coverpoint length;
    rises: coverpoint clocks {
      bins early = {[-CLOCKS_MOST:-1]};
      bins short_delay = {[0:2]};
      bins later = {[3:CLOCKS_MOST]};
    }
    all: cross behind_domain_reset, how_long, rises {
      ignore_bins no_reset_yet =
          binsof(behind_domain_reset) intersect {1} && binsof(rises.early);
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    edges = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.starts_training = 0;
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++)
      start_near_reset(.has_reset(i[0]), .length(start_length_e'(i[1])));
  endtask

  local task start_near_reset(bit has_reset, start_length_e length);
    int clocks_after = $urandom_range(CLOCKS_MOST);
    if (!has_reset && $urandom_range(1)) clocks_after = -clocks_after;
    env.remote.hold_in_reset(1);
    env.training_ends.may_fail_trainings = 1;
    take_link_down();
    wait (rdi_vif.pl_state_sts === StatusLinkError &&
          env.remote.status.state == StateReset);
    env.training_ends.may_fail_trainings = 0;
    edges.sample(has_reset, length, clocks_after);
    `uvm_info("start_edge", $sformatf("%s, %0d clocks after %s",
        length.name(), clocks_after, has_reset ? "a Domain Reset" : "Reset"),
        UVM_LOW)
    fork
      if (has_reset) testbench_clock_vif.apply_reset();
      else begin
        if (clocks_after < 0) repeat (-clocks_after) @(control_vif.cb);
        leave_to_reset();
      end
      begin
        if (has_reset) begin
          wait (control_vif.reset === 1);
          wait (control_vif.reset === 0);
        end else if (clocks_after >= 0)
          wait (rdi_vif.pl_state_sts === StatusReset);
        if (clocks_after > 0) repeat (clocks_after) @(control_vif.cb);
        write_start();
        repeat (2) @(control_vif.cb);
        if (length == StartLengthPulse) drop_start();
      end
    join
    await_training();
    env.remote.hold_in_reset(0);
    bring_up_link();
  endtask

  // training_trigger_checker decides whether a training had to start
  local task await_training();
    fork
      begin
        fork
          wait (control_vif.link_state === LINK_IN_SBINIT);
          #(cfg.reset_minimum() * logical_phy_config::CLOCK_PERIOD +
            2 * LONGEST_START);
        join_any
        disable fork;
      end
    join
  endtask
endclass
