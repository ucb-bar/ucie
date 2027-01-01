// Stalls in every phase of a word, which end in Active or with a change of
// state
class protocol_stall_sequence extends protocol_base_sequence;
  rand int unsigned stalls;
  constraint enough_for_every_phase_c { stalls inside {[20:40]}; }

  localparam int unsigned BURST_WORDS_MOST = 6;
  localparam int unsigned DISTANCE_MOST = 12;
  localparam int unsigned LONG_STALL_MOST = 100;
  localparam int unsigned RETRAIN_PERCENT = 25;
  localparam int unsigned LINKERROR_PERCENT = 5;
  localparam int unsigned HOLDS_PERCENT = 30;

  local bit is_finished;

  `uvm_object_utils(protocol_stall_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    set_enables('1);
    set_request(UserRequestActive, 1);
    wait_for_status(StatusActive);
    fork
      while (!is_finished) begin
        send_words($urandom_range(BURST_WORDS_MOST, 1));
        #($urandom_range(DISTANCE_MOST) * 1ns);
      end
      begin
        repeat (stalls) make_stall();
        is_finished = 1;
      end
    join
    settle();
  endtask

  local task make_stall();
    wait_for_status(StatusActive);
    #($urandom_range(DISTANCE_MOST) * 1ns);
    if (happens(RETRAIN_PERCENT)) command_adapter(StatusRetrain);
    else if (happens(LINKERROR_PERCENT)) command_adapter(StatusLinkError);
    else if (happens(HOLDS_PERCENT))
      hold_stall($urandom_range(LONG_STALL_MOST));
    else stall();
  endtask
endclass
