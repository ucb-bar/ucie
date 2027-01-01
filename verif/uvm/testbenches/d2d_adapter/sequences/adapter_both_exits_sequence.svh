// Two sides of the Adapter request LinkReset and Disabled, one shortly after
// the other or both at once
class adapter_both_exits_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 8;
  localparam int unsigned CLOSE_MOST = 8;
  localparam int unsigned FAR_MOST = 300;
  localparam int unsigned AT_ONCE_PERCENT = 25;

  `uvm_object_utils(adapter_both_exits_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      ask_for_both();
      #QUIET_TIME;
    end
    settle();
  endtask

  local task ask_for_both();
    exit_asker_e linkreset;
    exit_asker_e disabled;
    bit disabled_is_first;
    if (!std::randomize(linkreset, disabled, disabled_is_first) with {
          linkreset == ExitRequesterProtocolLayer &&
          disabled == ExitRequesterProtocolLayer ->
              !disabled_is_first;
        }) `uvm_fatal("randomize", "no valid choice of the two requests")
    `uvm_info("both", $sformatf("LinkReset by %s, Disabled by %s, first %s",
                                linkreset.name(), disabled.name(),
                                disabled_is_first ? "Disabled" : "LinkReset"),
              UVM_LOW)
    fork
      begin
        if (disabled_is_first) wait_between();
        ask(linkreset, RequestLinkReset);
      end
      begin
        if (!disabled_is_first) wait_between();
        ask(disabled, RequestDisabled);
      end
    join
  endtask

  local task ask(exit_asker_e asker, state_request_e goal);
    state_status_e reached;
    case (asker)
      ExitRequesterProtocolLayer: request_state(goal, reached);

      // If the link is down the remote would wait for the next training
      default:
        if (layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status))
          ask_remote(goal == RequestDisabled
                         ? SidebandMsgLinkMgmtAdapter0ReqDisable
                         : SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
    endcase
  endtask

  local task wait_between();
    if (happens(AT_ONCE_PERCENT)) return;
    #($urandom_range($urandom_range(1) ? CLOSE_MOST : FAR_MOST) * 1ns);
  endtask
endclass
