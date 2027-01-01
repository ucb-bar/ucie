// Retrains that either Adapter or both request during data transfer. All data
// has to arrive, because neither side may leave Active with pending data
class retrain_test extends every_rate_test;
  localparam int unsigned RETRAINS = 3;
  localparam int unsigned PAUSE_NS_MOST = 1500;

  `uvm_component_utils(retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    repeat (RETRAINS) begin
      fork
        send_both_ways();
        retrain();
      join
    end
    wait_for_arrival();
  endtask

  protected virtual task retrain();
    #($urandom_range(PAUSE_NS_MOST) * 1ns);
    fork
      wait (env.remote.status.state == StatePhyRetrain);
      randcase
        1: request_local_retrain();
        1: env.remote.request_retrain();
        1: fork
          request_local_retrain();
          env.remote.request_retrain();
        join
      endcase
    join
    bring_up_link();
  endtask
endclass
