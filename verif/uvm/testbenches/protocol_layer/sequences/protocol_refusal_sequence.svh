// Adapter enters Active.PMNAK without a request for L1 or L2. The block has
// to return to Active without a request of the user, and the link has to work
// as before.
class protocol_refusal_sequence extends protocol_base_sequence;
  rand int unsigned rounds;
  constraint a_few_c { rounds inside {[3:8]}; }

  localparam int unsigned WORDS_MOST = 10;
  localparam int unsigned DISTANCE_MOST = 100;

  `uvm_object_utils(protocol_refusal_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    set_enables('1);
    set_request(UserRequestActive, 1);
    repeat (rounds) begin
      wait_for_status(StatusActive);
      fork
        exchange_words($urandom_range(WORDS_MOST, 1),
                       $urandom_range(WORDS_MOST, 1));
        begin
          #($urandom_range(DISTANCE_MOST) * 1ns);
          command_adapter(StatusActivePmnak);
          wait_for_status(StatusActivePmnak);
        end
      join
    end
    settle();
    set_request(UserRequestRetrain, 1);
    wait_for_status(StatusRetrain);
    settle();
    fail_in_reset();
  endtask

  // LinkError of the Adapter, during which the clock may be off
  local task fail_in_reset();
    p_sequencer.fdi_sequencer.cfg.holds_start = 1;
    command_adapter(StatusLinkReset);
    wait_for_status(StatusReset);
    command_adapter(StatusLinkError);
    wait_for_status(StatusLinkError);
    p_sequencer.fdi_sequencer.cfg.holds_start = 0;
    settle();
  endtask
endclass
