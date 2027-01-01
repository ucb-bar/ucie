// Reset arrives while the controller is busy, and afterwards the link has
// to come up as after the first reset
class adapter_reset_moment_sequence extends adapter_base_sequence;
  typedef enum int {MomentInTraining, MomentInExchange, MomentInActiveHandshake, MomentInStall,
                MomentInOwnStall, MomentInRetrain, MomentInLinkError, MomentInLinkReset,
                MomentInAccess} moment_e;

  localparam int unsigned ROUNDS = 10;
  localparam int unsigned CLOCKS_MOST = 40;

  // Open stall request and a queued access last only a few clocks
  localparam int unsigned FEW_CLOCKS = 6;

  localparam int unsigned RESET_CLOCKS_MOST = 12;

  `uvm_object_utils(adapter_reset_moment_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      moment_e moment;
      if (!std::randomize(moment)) `uvm_fatal("randomize", "moment")
      settle();
      reach(moment);
      repeat ($urandom_range($urandom_range(1) ? FEW_CLOCKS : CLOCKS_MOST))
        @(posedge clock_reset_vif.clock);
      `uvm_info("reset", $sformatf("%s, RDI in %s and FDI in %s", moment.name(),
                                   status_name(p_sequencer.rdi_sequencer.link.status),
                                   status_name(p_sequencer.fdi_sequencer.link.status)
                                   ), UVM_LOW)
      clock_reset_vif.apply_reset($urandom_range(RESET_CLOCKS_MOST, 1));
    end
    settle();
  endtask

  // Starts from a link that is up
  local task reach(moment_e moment);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    case (moment)
      MomentInTraining, MomentInExchange, MomentInActiveHandshake: begin
        take_link_down();
        ask_for_active();
        if (moment == MomentInTraining) rdi.wait_for_training();
        else rdi.wait_for_status(StatusActive);
        if (moment == MomentInActiveHandshake)
          while (!p_sequencer.partner.is_agreed() &&
                 rdi.status === StatusActive)
            @(posedge clock_reset_vif.clock);
      end
      MomentInAccess: open_access();
      default: begin
        start_change(moment);
        if (moment == MomentInStall)
          wait (rdi.is_leaving || rdi.status !== StatusActive);
        else if (moment == MomentInOwnStall)
          wait (p_sequencer.fdi_sequencer.link.asks_for_stall ||
                p_sequencer.fdi_sequencer.link.status !== StatusActive);
        else wait (rdi.status !== StatusActive);
      end
    endcase
  endtask

  local task ask_for_active();
    fork
      begin
        state_status_e reached;
        request_state(RequestActive, reached);
      end
    join_none
  endtask

  // Command ends with the reset at the latest
  local task start_change(moment_e moment);
    state_status_e target;
    case (moment)
      MomentInLinkError: target = StatusLinkError;
      MomentInLinkReset: target = StatusLinkReset;
      default:           target = StatusRetrain;
    endcase
    fork
      command_phy(target);
    join_none
  endtask

  // Software waits for the remote, on the testbenches that have a mailbox
  local task open_access();
    if (p_sequencer.mailbox_sequencer == null) return;
    fork
      begin
        mailbox_access access = mailbox_access::type_id::create("access");
        start_item(access, -1, p_sequencer.mailbox_sequencer);
        if (!access.randomize() with {flaw == MailboxFlawNone; gap == 0;})
          `uvm_fatal("randomize", "mailbox access")
        finish_item(access);
      end
    join_none
  endtask
endclass
