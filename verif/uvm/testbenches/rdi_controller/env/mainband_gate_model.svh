// Model of the mainband gates, which use their own clocks. Each gate follows
// the block's request after a clock domain crossing, and the block must wait
// for it
class mainband_gate_model extends uvm_component;
  virtual phy_control_if phy_control_vif;
  random_delay crossing_delay;

  local layer_acknowledger transmitter;
  local layer_acknowledger echo;
  local layer_acknowledger receiver;

  localparam int unsigned CROSSING_MOST = 6;

  // Injected fault that leaves the receiver open far too long after a failure
  // of the PHY
  localparam int unsigned STUCK_CLOCKS = 13_000;
  local bit may_be_stuck;
  local bit was_failing;
  local int unsigned stuck_left;

  `uvm_component_utils(mainband_gate_model)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_control_if)::get(this, "", "vif", phy_control_vif))
      `uvm_fatal("no_interface", "no phy_control_if named vif")
    crossing_delay = random_delay::type_id::create("crossing_delay");
    crossing_delay.set_range(0, CROSSING_MOST);
    crossing_delay.vary();
    transmitter = create_gate("transmitter");
    echo = create_gate("echo");
    receiver = create_gate("receiver");
  endfunction

  local function layer_acknowledger create_gate(string name);
    layer_acknowledger gate = layer_acknowledger::type_id::create(name);
    gate.answer_delay = crossing_delay;
    return gate;
  endfunction

  virtual task run_phase(uvm_phase phase);
    may_be_stuck = $test$plusargs("error=gate_never_shuts") &&
                   !$test$plusargs("no_fault");
    show_gates();
    forever begin
      @(phy_control_vif.driver_cb);
      if (phy_control_vif.driver_cb.reset !== 0) begin
        transmitter.restart();
        echo.restart();
        receiver.restart();
      end else begin
        follow_failure();
        echo.step(transmitter.acknowledge);
        transmitter.step(phy_control_vif.driver_cb.ready_gate);
        if (stuck_left > 0) stuck_left--;
        else receiver.step(phy_control_vif.driver_cb.receiver_hold);
      end
      show_gates();
    end
  endtask

  // Applies only while the receiver is still open, as the wait has no effect
  // otherwise
  local function void follow_failure();
    bit is_failing = phy_control_vif.link_error_asked === 1;
    if (may_be_stuck && is_failing && !was_failing && !receiver.acknowledge)
      stuck_left = STUCK_CLOCKS;
    was_failing = is_failing;
  endfunction

  local function void show_gates();
    phy_control_vif.driver_cb.transmitter_open <= transmitter.acknowledge;
    phy_control_vif.driver_cb.ready_echo <= echo.acknowledge;
    phy_control_vif.driver_cb.receiver_shut <= receiver.acknowledge;
  endfunction
endclass
