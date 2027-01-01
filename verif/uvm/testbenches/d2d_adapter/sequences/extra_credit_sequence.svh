// Remote that can accept more than four requests at once may announce it with
// "an extra (N-4) credit returns" on each new link. The counter of the design
// has to stay at its maximum then, and must not wrap to 0
class extra_credit_sequence extends adapter_base_sequence;
  localparam int unsigned CREDITS_IN_MESSAGE = 4;
  localparam realtime PAUSE_UNIT = 1ns;
  localparam int unsigned PAUSE_MOST = 400;

  // Up to more than any counter could hold
  rand int unsigned extra;
  constraint often_none_c {
    extra dist {0 := 60, [1:12] :/ 20, [60:140] :/ 20};
  }

  `uvm_object_utils(extra_credit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // One at a time, so that they don't delay other traffic for long
  virtual task body();
    if (extra == 0) return;
    `uvm_info("extra_credits", $sformatf("%0d on each link", extra), UVM_LOW)
    forever begin
      p_sequencer.partner.wait_for_active();
      for (int unsigned left = extra;
           left != 0 && p_sequencer.partner.is_in_active();) begin
        int unsigned count = $urandom_range(
            left < CREDITS_IN_MESSAGE ? left : CREDITS_IN_MESSAGE, 1);
        return_credits(count);
        left -= count;
        #($urandom_range(PAUSE_MOST) * PAUSE_UNIT);
      end
      p_sequencer.partner.wait_for_exit();
    end
  endtask

  local task return_credits(int unsigned count);
    sideband_message_sequence message =
        sideband_message_sequence::type_id::create("message");
    message.message = SidebandMsgNopCrd;
    message.message_info = count;
    message.start(p_sequencer.remote_sequencer, this);
  endtask
endclass
