// The Protocol Layer requests an exit while the exchange is still open, and the
// Adapter has no credit left to forward it. The remote extends the exchange
// with repeated Stalls. They only restart the time of the exchange, and the
// request keeps its own
class adapter_stalled_request_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 3;
  localparam int unsigned STALLS_LEAST = 2;
  localparam int unsigned STALLS_MOST = 4;
  localparam int unsigned ASKING_CLOCKS_MOST = 100;

  // More than the checkers allow
  localparam int unsigned TIMEOUTS_MOST = 3;

  localparam string STALLED_BEFORE_SENT = "exchange_stalled_before_request_left";

  // Set by the test
  realtime timeout;

  `uvm_object_utils(adapter_stalled_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one(STALLED_BEFORE_SENT);
    repeat (ROUNDS) begin
      settle();
      hold_request_back();
    end
    settle();
  endtask

  local task hold_request_back();

    // Advertisement uses the one credit that is left
    spend_credits(1);
    take_link_down();
    p_sequencer.partner.withholds[SidebandMsgAdvCapAdapter] = 1;
    ask_above(RequestActive);
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
    wait_clocks($urandom_range(ASKING_CLOCKS_MOST));
    ask_above($urandom_range(1) ? RequestLinkReset : RequestDisabled);
    draw_out_exchange();
    wait_for_consequence();
    p_sequencer.partner.withholds[SidebandMsgAdvCapAdapter] = 0;
    let_go();
  endtask

  local task draw_out_exchange();
    repeat ($urandom_range(STALLS_MOST, STALLS_LEAST)) begin
      sideband_stall_sequence stall =
          sideband_stall_sequence::type_id::create("stall");
      #(timeout * $urandom_range(90, 60) / 100);
      if (p_sequencer.rdi_sequencer.link.status != StatusActive) return;
      stall.message = SidebandMsgAdvCapAdapter;
      stall.start(p_sequencer.remote_sequencer, this);
      if (p_sequencer.rdi_sequencer.link.status == StatusActive &&
          p_sequencer.fdi_sequencer.link.status == StatusReset)
        situation_log::note(STALLED_BEFORE_SENT);
    end
  endtask

  local task wait_for_consequence();
    fork begin
      fork
        wait (p_sequencer.rdi_sequencer.link.status !== StatusActive);
        #(TIMEOUTS_MOST * timeout);
      join_any
      disable fork;
    end join
  endtask

  // Runs in the background, as the state may never be reached
  local task ask_above(state_request_e goal);
    fork
      begin
        state_status_e reached;
        request_state(goal, reached);
      end
    join_none
  endtask
endclass
