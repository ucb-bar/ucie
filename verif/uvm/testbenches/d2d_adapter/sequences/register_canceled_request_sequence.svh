// PHY never answers the first wake after a reset, so the request of the
// mailbox stays in the queue of the Adapter. Software resets the link in the
// meantime, so no access waits for the request any more as its time ends
class register_canceled_request_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 8;
  localparam int unsigned RESET_AFTER_MOST = 100;
  localparam int unsigned CLOCKS_BEHIND = 100;

  `uvm_object_utils(register_canceled_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      if (mailbox_is_stuck) return;
      settle();
      begin_without_wake();
      fork
        use_mailbox(1, 1);
        begin
          @triggered;
          wait_clocks($urandom_range(RESET_AFTER_MOST, 1));
          reset_link(1);
          wait_clocks(timeout_cycles + CLOCKS_BEHIND);
          let_go();
        end
      join
      wait fork;
    end
    settle();
  endtask

  local task begin_without_wake();
    p_sequencer.rdi_sequencer.cfg.withholds_wake = 1;
    clock_reset_vif.apply_reset();
    fork
      begin
        state_status_e reached;
        request_state(RequestActive, reached);
      end
    join_none
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
  endtask
endclass
