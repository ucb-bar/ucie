// The remote requests the design's Track pattern in ACTIVE, and the request
// waits behind the messages of its Adapter until the remote is in PHYRETRAIN.
// The request still belongs to ACTIVE, and the design responds to it
class late_pattern_test extends link_up_test;
  localparam int unsigned EPISODES = 16;
  localparam int unsigned TALKERS = 6;
  localparam realtime TIME_TO_FILL = 2us;
  localparam int unsigned REQUEST_NS_MOST = 1000;

  local bit is_over;

  `uvm_component_utils(late_pattern_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EPISODES) begin
      is_over = 0;
      fork
        repeat_talk();
        begin
          #(TIME_TO_FILL);
          fork
            calibrate();
            leave_active();
          join
        end
      join
      exchange_data();
    end
  endtask

  // Remote that has left ACTIVE sends no request
  local task calibrate();
    #($urandom_range(REQUEST_NS_MOST) * 1ns);
    if (env.remote.status.state == StateActive)
      env.remote.recalibration.calibrate(0);
  endtask

  local task leave_active();
    request_local_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    is_over = 1;
    bring_up_link();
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

  // Addressed to the local Adapter, which ignores it
  local task talk();
    early_message_sequence message =
        early_message_sequence::type_id::create("message");
    message.number = 16'($urandom());
    message.start(env.sideband.sequencer);
  endtask
endclass
