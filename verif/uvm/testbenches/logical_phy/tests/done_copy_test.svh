// Remote repeats {SBINIT done req} after the design's response to the first
// one, while the design still waits in SBINIT or continues the training. The
// link has to come up regardless
class done_copy_test extends link_up_test;
  localparam int unsigned EPISODES = 8;

  // From directly after the design's response until MBTRAIN
  localparam int unsigned PAUSES[] = '{0, 200, 3000, 30000};

  local exit_watch watch;

  `uvm_component_utils(done_copy_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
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
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      // Local Adapter ends the link, and no training may fail
      env.training_ends.may_fail_trainings = 1;
      end_link();
      env.training_ends.may_fail_trainings = 0;
      watch.start_over();
      fork
        bring_up_link();
        send_copies(PAUSES[i % PAUSES.size()]);
      join
      exchange_data();
    end
  endtask

  local task send_copies(int unsigned longest_pause);
    while (!watch.has_answered(SidebandMsgSbInitDoneResp)) @(control_vif.cb);
    repeat ($urandom_range(2, 1)) begin
      #($urandom_range(longest_pause) * 1ns);
      env.remote.messages.send_unexpected_message(SidebandMsgSbInitDoneReq);
    end
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.done_copies.copies_judged < EPISODES)
      `uvm_error("copies_sent", $sformatf(
          "expected %0d copies at least, actual %0d", EPISODES,
          env.done_copies.copies_judged))
  endfunction
endclass
