// PHY leaves LinkError on its own, as after a reset of its own, while the
// Protocol Layer requests Disabled or LinkReset
class register_reset_in_error_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned DOWN_CLOCKS_LEAST = 200;
  localparam int unsigned DOWN_CLOCKS_MOST = 600;

  // Set by the test
  realtime clock_period;

  `uvm_object_utils(register_reset_in_error_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_config protocol = p_sequencer.fdi_sequencer.cfg;
    int unsigned usual_end = phy.ends_itself_percent;
    realtime usual_time = phy.link_down_time;
    protocol.asks_down_in_linkerror = 1;
    repeat (ROUNDS) begin
      state_status_e reached;
      settle();
      phy.ends_itself_percent = 100;
      phy.link_down_time = clock_period *
          $urandom_range(DOWN_CLOCKS_MOST, DOWN_CLOCKS_LEAST);
      take_link_down();
      wait (p_sequencer.fdi_sequencer.link.status === StatusLinkError);
      request_state($urandom_range(1) ? RequestDisabled : RequestLinkReset,
                    reached);
    end
    phy.ends_itself_percent = usual_end;
    phy.link_down_time = usual_time;
    protocol.asks_down_in_linkerror = 0;
    settle();
  endtask
endclass
