// Adapter delays every response and every status change
class protocol_handshake_sequence extends protocol_base_sequence;
  rand int unsigned rounds;
  constraint a_few_c { rounds inside {[4:10]}; }

  localparam int unsigned HOLD_MOST = 300;
  localparam int unsigned WORDS_MOST = 10;

  `uvm_object_utils(protocol_handshake_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    set_enables(report_enables_s'($urandom));
    repeat (rounds) begin
      come_up();
      use_link();
      go_down();
    end
    settle();
  endtask

  local task hold();
    #($urandom_range(HOLD_MOST) * 1ns);
  endtask

  // Independent delays, so the responses end in any order
  local task come_up();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    adapter.withholds_wake = $urandom_range(1);
    adapter.holds_training = $urandom_range(1);
    p_sequencer.permission.shows_presence = $urandom_range(1);
    p_sequencer.permission.set_entry(StatusActive, $urandom_range(1));
    fork
      begin
        // Adapter may have opened the receiver by then
        if ($urandom_range(1)) hold();
        set_request(UserRequestActive, 1);
      end
      begin
        hold();
        adapter.withholds_wake = 0;
      end
      begin
        hold();
        adapter.holds_training = 0;
      end
      begin
        hold();
        p_sequencer.permission.shows_presence = 1;
      end
      begin
        hold();
        p_sequencer.permission.set_entry(StatusActive, 1);
      end
    join
    wait_for_status(StatusActive);
  endtask

  local task use_link();
    fork
      exchange_words($urandom_range(WORDS_MOST, 1),
                     $urandom_range(WORDS_MOST, 1));
      repeat ($urandom_range(3)) reopen_receiver();
      repeat ($urandom_range(3)) hold_clock();
    join
  endtask

  local task reopen_receiver();
    #($urandom_range(WORDS_MOST) * 1ns);
    give(make_item(LayerOperationReopenReceiver));
  endtask

  local task hold_clock();
    #($urandom_range(HOLD_MOST) * 1ns);
    give(make_item(LayerOperationHoldClock));
  endtask

  // Next word or request of the user waits for the clock as well
  local task go_down();
    user_request_e way_down =
        user_request_e'($urandom_range(UserRequestLinkError, UserRequestLinkReset));
    p_sequencer.fdi_sequencer.cfg.withholds_wake = $urandom_range(1);
    set_request(UserRequestActive, $urandom_range(1));
    set_request(way_down, 1);
    wait (is_link_down(p_sequencer.fdi_sequencer.link.status));
    set_request(way_down, 0);
    hold_clock();
    hold();
    p_sequencer.fdi_sequencer.cfg.withholds_wake = 0;
  endtask
endclass
