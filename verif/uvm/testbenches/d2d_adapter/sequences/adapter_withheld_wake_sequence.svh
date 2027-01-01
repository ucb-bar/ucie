// PHY never answers the first wake after a reset, so nothing leaves on RDI.
// The answers for the remote and the requests of the Protocol Layer to the PHY
// accumulate, each kind in a queue of its own, until all tags are in use
class adapter_withheld_wake_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 3;

  // More than the number of tags. Only a part of those over FDI is for the PHY
  localparam int unsigned REMOTE_READS = 40;
  localparam int unsigned PROTOCOL_READS = 120;

  // Until no side can send another request
  localparam int unsigned HELD_CLOCKS = 4000;

  // Set by the test
  sideband_link_checker link_checker;

  `uvm_object_utils(adapter_withheld_wake_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      p_sequencer.rdi_sequencer.cfg.withholds_wake = 1;
      clock_reset_vif.apply_reset();
      fork
        begin
          state_status_e reached;
          request_state(RequestActive, reached);
        end
      join_none
      p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
      fork
        read_registers(p_sequencer.remote_sequencer, REMOTE_READS);
        read_registers(p_sequencer.software_sequencer, PROTOCOL_READS);
      join_none
      wait_clocks(HELD_CLOCKS);
      link_checker.restart_response_times();
      let_go();
      wait fork;
    end
    settle();
  endtask

  local task read_registers(sideband_sequencer side, int unsigned reads);
    sideband_register_sequence traffic =
        sideband_register_sequence::type_id::create("traffic");
    if (!traffic.randomize() with {
          disable soft accesses;
          accesses == reads;
        }) `uvm_fatal("randomize", "register accesses")
    traffic.only_reads = 1;
    traffic.start(side, this);
  endtask
endclass
