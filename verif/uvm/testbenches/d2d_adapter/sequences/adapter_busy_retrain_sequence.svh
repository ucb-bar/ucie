// Link retrains as the Adapter requests Active on a busy bus. The request
// then waits behind completions and has to be dropped, as the Adapter sends a
// new one after the Retrain
class adapter_busy_retrain_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 25;

  // Clocks from the exchange to the Retrain
  localparam int unsigned HEAD_START_MOST = 40;

  // Limit for the exchange, which may never end
  localparam int unsigned EXCHANGE_MOST = 4000;

  `uvm_object_utils(adapter_busy_retrain_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      take_link_down();
      fork
        settle();
        begin
          p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
          keep_bus_busy();
          wait_for_exchange();
          wait_clocks($urandom_range(HEAD_START_MOST));
          if (p_sequencer.rdi_sequencer.link.status == StatusActive)
            command_phy(StatusRetrain);
        end
      join
      wait fork;
    end
    settle();
  endtask

  local task wait_for_exchange();
    repeat (EXCHANGE_MOST) begin
      if (p_sequencer.partner.is_agreed()) return;
      wait_clocks(1);
    end
  endtask

  local task keep_bus_busy();
    fork
      begin
        sideband_register_sequence traffic =
            sideband_register_sequence::type_id::create("traffic");
        if (!traffic.randomize() with {accesses inside {[10:20]};})
          `uvm_fatal("randomize", "register accesses")
        traffic.only_reads = 1;
        traffic.start(p_sequencer.remote_sequencer, this);
      end
    join_none
  endtask
endclass
