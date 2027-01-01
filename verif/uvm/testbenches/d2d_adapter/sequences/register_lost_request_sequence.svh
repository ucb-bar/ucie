// Case of adapter_lost_request_sequence, with the result that software
// reads in the registers. The link ends while the request of the mailbox waits
// for a credit, as it leaves or as its answer arrives, and software uses the
// mailbox continuously
class register_lost_request_sequence extends register_base_sequence;
  typedef enum int {MomentWaitForCredit, MomentRequestLeaves, MomentRequestAnswered} moment_e;

  localparam int unsigned ROUNDS = 9;
  localparam int unsigned WAITING_CLOCKS = 80;
  localparam int unsigned LEAVING_CLOCKS = 24;
  localparam int unsigned ANSWER_CLOCKS = 6;

  // Set by the test
  virtual rdi_if rdi_vif;

  `uvm_object_utils(register_lost_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    for (int i = 0; i < ROUNDS && !mailbox_is_stuck; i++) begin
      settle();
      lose_request(moment_e'(i % 3));
      start_on_new_link();
    end
    settle();
  endtask

  local task lose_request(moment_e moment);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    if (moment == MomentWaitForCredit) begin
      phy.withholds_credits = 1;
      while (!mailbox_is_stuck &&
             p_sequencer.rdi_sequencer.link.credits_owed < phy.lower_config_credits)
        use_mailbox(1, 1);
    end
    fork
      use_mailbox(1, 1);
      begin
        @triggered;
        wait_for(moment);
        leave();
      end
    join
    phy.withholds_credits = 0;
  endtask

  local task wait_for(moment_e moment);
    case (moment)
      MomentWaitForCredit: wait_clocks($urandom_range(WAITING_CLOCKS));
      MomentRequestLeaves: wait_clocks($urandom_range(LEAVING_CLOCKS));
      default:             begin
        // Long enough for any answer that the remote of this test gives
        for (int i = 0; i < WAITING_CLOCKS &&
                        rdi_vif.monitor_cb.pins.pl_cfg_vld !== 1; i++)
          @(rdi_vif.monitor_cb);
        wait_clocks($urandom_range(ANSWER_CLOCKS));
      end
    endcase
  endtask

  // LinkError needs no handshake, and so follows the answer most closely
  local task leave();
    randcase
      4: command_phy(StatusLinkError);
      1: command_phy(StatusLinkReset);
      1: command_phy(StatusDisabled);
    endcase
  endtask

  local task start_on_new_link();
    bit is_up = 0;
    fork
      begin
        settle();
        is_up = 1;
      end
      while (!is_up && !mailbox_is_stuck) use_mailbox(1, 1);
    join
  endtask
endclass
