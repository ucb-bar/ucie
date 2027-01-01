// Neither the local software nor the local Adapter requests a training. The
// pattern of the remote alone has to wake the design. Then both sides are idle
// for longer than the time limit of a training state, and the link has to stay
// in Active, which has no such limit
class wake_up_test extends every_rate_test;
  localparam int unsigned SHARE = 100;
  localparam int unsigned IDLE_PERCENT = 170;

  // Word clock of the Receiver during the idle time
  local virtual word_port_if word_port_vif;
  local bit is_idle;
  local int unsigned edges;
  local realtime last_edge;
  local realtime longest_stop;

  `uvm_component_utils(wake_up_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual word_port_if)::get(this, "", "words", word_port_vif))
      `uvm_fatal("missing_interface", "no word_port_if named words")
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.starts_training = 1;
  endfunction

  virtual task run_stimulus();
    predict_link();
    testbench_clock_vif.apply_reset();
    wait (env.remote.status.state == StateSbInit);
    wait (env.remote.status.state != StateSbInit);
    if (env.remote.status.state != StateMbInitParam)
      `uvm_error("sbinit_started_by_pattern", $sformatf(
          "expected the remote in MBINIT_PARAM after SBINIT, actual %s",
          env.remote.status.state.name()))
    wait (env.remote.status.state inside {StateLinkInit, StateTrainError, StateReset});
    if (env.remote.status.state != StateLinkInit)
      `uvm_error("sbinit_started_by_pattern", $sformatf(
          "expected a training up to LINKINIT, actual %s",
          env.remote.status.state.name()))
    bring_up_link();
    exchange_data();
    stay_idle();
    exchange_data();
    check_link();
  endtask

  local task watch_clock();
    forever begin
      @(posedge word_port_vif.receive_clock);
      if (!is_idle) continue;
      edges++;
      if ($realtime - last_edge > longest_stop)
        longest_stop = $realtime - last_edge;
      last_edge = $realtime;
    end
  endtask

  local function void note_clock();
    is_idle = 0;
    if ($realtime - last_edge > longest_stop)
      longest_stop = $realtime - last_edge;
    `uvm_info("idle_clock", $sformatf("%s, longest stop %0.0f ns, %0d edges",
        env.remote.status.rate.name(), longest_stop / 1ns, edges), UVM_LOW)
  endfunction

  local task stay_idle();
    int unsigned ended_before = env.training_ends.links_ended;
    last_edge = $realtime;
    is_idle = 1;
    fork
      watch_clock();
    join_none
    #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD * IDLE_PERCENT /
      SHARE);
    if (env.remote.status.state != StateActive ||
        env.training_ends.links_ended != ended_before)
      `uvm_error("active_holds", $sformatf(
          "expected the link to stay in ACTIVE, actual %s",
          env.remote.status.state.name()))
    note_clock();
  endtask
endclass
