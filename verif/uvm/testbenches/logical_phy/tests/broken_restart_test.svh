// Remote restarts while the design is still in Active, and loses its power
// again within a word of its pattern. That partial word isn't a packet, so the
// design has nothing to report. The link comes up once both sides have detected
// the end
class broken_restart_test extends power_loss_test;
  localparam int unsigned LONG_PERCENT = 20;
  localparam int unsigned BREAKS_MOST = 3;
  localparam int unsigned FIRST_PERCENT = 40;

  `uvm_component_utils(broken_restart_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual task run_episode();
    drop_in_active(.is_long(happens(LONG_PERCENT)));
    exchange_data();
  endtask

  protected virtual task remote_is_back();
    repeat ($urandom_range(BREAKS_MOST, 1)) begin
      wait (env.remote.status.state == StateSbInit);
      env.remote.power.cut_within_pattern(.is_first(happens(FIRST_PERCENT)));

      // The monitor reports a truncated word with the next word, so this
      // completes the last report
      catcher.start_fault();
      wait (env.remote.status.state == StateReset);
    end
  endtask
endclass
