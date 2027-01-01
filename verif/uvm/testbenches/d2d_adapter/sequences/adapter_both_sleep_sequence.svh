// Protocol Layer and the remote request a power management state at about
// the same time, so only the choice never to enter one keeps the link in Active
class adapter_both_sleep_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;

  // Clocks between the two requests, either about one or up to the time that
  // the refusal of a PM request may take
  localparam int unsigned CLOSE_MOST = 20;
  localparam int unsigned FAR_MOST = 2000;

  `uvm_object_utils(adapter_both_sleep_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      state_status_e reached;
      state_request_e goal = $urandom_range(1) ? RequestL1 : RequestL2;
      bit remote_is_first = $urandom_range(1);
      time gap = $urandom_range($urandom_range(1) ? CLOSE_MOST : FAR_MOST) *
                 1ns;
      fork
        begin
          if (remote_is_first) #(gap);
          request_state(goal, reached);
        end
        begin
          if (!remote_is_first) #(gap);
          ask_remote($urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqL1
                                       : SidebandMsgLinkMgmtAdapter0ReqL2);
        end
      join
      settle();
    end
  endtask
endclass
