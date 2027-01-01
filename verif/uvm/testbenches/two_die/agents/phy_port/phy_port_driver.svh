// Answers the controller in place of the PHY, with delays from a sequence
class phy_port_driver extends uvm_driver #(phy_answer_item);
  localparam logic [3:0] SLOWEST = 4'd0;
  localparam realtime    SLICE   = 100ns;

  phy_port_cfg cfg;

  local virtual phy_port_if phy_port_vif;

  // Change of rate and the clock switch are answered in parallel
  local semaphore    one_at_a_time = new(1);
  local int unsigned changes;

  `uvm_component_utils(phy_port_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    phy_port_vif            = cfg.phy_port_vif;
    phy_port_vif.answering  = 1;
    phy_port_vif.by_request = cfg.by_request;
    fork
      forever answer_rate();
      forever answer_switch();
    join
  endtask

  local task next_times(output phy_answer_item times);
    one_at_a_time.get();
    seq_item_port.get(times);
    one_at_a_time.put();
  endtask

  // Reset of the controller cancels the request. The controller repeats it
  // after the reset, so the old request must not be answered then.
  local task answer_rate();
    phy_answer_item times;
    bit             was_reset;
    while (phy_port_vif.cb.rate_req !== 1'b1) @(phy_port_vif.cb);
    next_times(times);
    `uvm_info("phy_answer", {"new rate, ", times.convert2string()}, UVM_HIGH)
    wait_or_reset(times.take_ns, was_reset);
    if (was_reset) return;
    phy_port_vif.show_lock = 0;
    phy_port_vif.keep_old  = 0;
    wait_or_reset(times.answer_ns, was_reset);
    if (!was_reset) phy_port_vif.cb.ack <= 1;
    show_lock_after(times.lock_ns);
    if (was_reset) return;
    do @(phy_port_vif.cb); while (phy_port_vif.cb.rate_req === 1'b1);
    wait_long(times.drop_ns);
    #(cfg.stay_up_ns * 1ns);
    cfg.stay_up_ns = 0;
    @(phy_port_vif.cb);
    phy_port_vif.cb.ack <= 0;
    @(phy_port_vif.cb);
  endtask

  // Software can shorten the time limit of a training state while a long delay
  // that was drawn earlier is still running. The answer has to fit into the new
  // limit.
  local task wait_long(int unsigned wait_ns);
    realtime start = $realtime;
    realtime remaining_time;
    do begin
      remaining_time = (wait_ns < cfg.long_ns ? wait_ns : cfg.long_ns) * 1ns -
             ($realtime - start);
      if (remaining_time > 0) #(remaining_time < SLICE ? remaining_time : SLICE);
    end while (remaining_time > SLICE);
  endtask

  // If a reset occurs, ends early, but only once the reset is over
  local task wait_or_reset(int unsigned wait_ns, output bit was_reset);
    fork begin
      fork
        wait_long(wait_ns);
        while (phy_port_vif.cb.reset !== 1'b1) @(phy_port_vif.cb);
      join_any
      disable fork;
    end join
    @(phy_port_vif.cb);
    was_reset = phy_port_vif.cb.reset === 1'b1;
    while (phy_port_vif.cb.reset === 1'b1) @(phy_port_vif.cb);
  endtask

  // Next change can begin first, which cancels this lock
  local task show_lock_after(int unsigned wait_ns);
    changes++;
    fork
      begin
        automatic int unsigned change_number = changes;
        #(wait_ns * 1ns);
        @(phy_port_vif.cb);
        if (change_number == changes && !phy_port_vif.keep_old)
          phy_port_vif.show_lock = !cfg.only_slowest || phy_port_vif.rate == SLOWEST;
      end
    join_none
  endtask

  local task answer_switch();
    phy_answer_item times;
    bit             at_once;
    while (phy_port_vif.cb.switch_done !== !phy_port_vif.switched) @(phy_port_vif.cb);
    next_times(times);
    at_once = times.switch_ns + cfg.switch_over_ns == 0;
    #(times.switch_ns * 1ns);
    if (phy_port_vif.switched === 1'b0) begin
      #(cfg.switch_over_ns * 1ns);
      cfg.switch_over_ns = 0;
      if (!at_once) @(phy_port_vif.cb);
      if (phy_port_vif.cb.switch_done !== 1'b1) return;
    end else wait (!cfg.keep_own_clk);
    phy_port_vif.cb.switched <= !phy_port_vif.switched;
    @(phy_port_vif.cb);
    @(phy_port_vif.cb);
  endtask
endclass
