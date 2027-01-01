// Remote sends a TX adjust request and leaves ACTIVE with that request
// pending. It then has to finish the flow without the response. The local
// Adapter sends many messages, so a response may be in the design's queue until
// the end of the flow arrives
class early_finish_test extends link_up_test;
  localparam int unsigned EPISODES = 12;
  localparam int unsigned TALKERS = 6;

  // TX adjust request follows once the pattern has been sampled. The
  // Retrain takes a few messages, so the local Adapter requests it up to this
  // long before the TX adjust request
  localparam int unsigned LOOK_NS = 2000;
  localparam int unsigned AHEAD_NS_MOST = 800;

  local bit is_over;

  `uvm_component_utils(early_finish_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.adjusts_at_runtime = 1;
    cfg.remote.adjusts_at_runtime = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    env.remote.recalibration.look_time = LOOK_NS * 1ns;
    repeat (EPISODES) begin
      is_over = 0;
      fork
        begin
          env.remote.recalibration.calibrate(1);
          is_over = 1;
        end
        repeat_talk();
        leave_active();
      join
      exchange_data();
    end
  endtask

  local task leave_active();
    int unsigned looks = env.remote.recalibration.looks_begun;
    wait (env.remote.recalibration.looks_begun != looks);
    #((LOOK_NS - $urandom_range(AHEAD_NS_MOST)) * 1ns);
    request_local_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    fork
      bring_up_link();
      begin
        wait (env.remote.status.state != StatePhyRetrain);
        is_over = 1;
      end
    join
  endtask

  local task repeat_talk();
    fork
      begin
        repeat (TALKERS) fork
          while (!is_over) talk();
        join_none
        wait fork;
      end
    join
  endtask

  local task talk();
    early_message_sequence message =
        early_message_sequence::type_id::create("message");
    message.number = 16'($urandom());
    message.start(env.adapter_messages.bus.sequencer);
  endtask
endclass
