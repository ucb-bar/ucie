// PHY leaves Disabled, LinkReset and LinkError on its own, as after a reset
// of its own. It does so while the Adapter still requests the state that it
// leaves or one of higher priority, or in the clocks around the one in which
// the Adapter changes its request to Active
class adapter_own_way_out_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 40;
  localparam int unsigned DOWN_CLOCKS_MOST = 60;
  localparam int unsigned WAIT_CLOCKS_MOST = 40;

  // Remote has to agree before the Adapter requests the state of higher
  // priority
  localparam int unsigned AGREED_CLOCKS_MOST = 400;

  // Set by the test
  realtime clock_period;

  `uvm_object_utils(adapter_own_way_out_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned usual_end = phy.ends_itself_percent;
    realtime usual_time = phy.link_down_time;
    repeat (ROUNDS) begin
      settle();
      phy.ends_itself_percent = 100;
      phy.link_down_time = $urandom_range(DOWN_CLOCKS_MOST) * clock_period;
      go_down();
      wait_clocks($urandom_range(WAIT_CLOCKS_MOST));
    end
    phy.ends_itself_percent = usual_end;
    phy.link_down_time = usual_time;
    settle();
  endtask

  local task go_down();
    state_status_e reached;
    randcase
      4: request_state(RequestDisabled, reached);
      1: request_state(RequestLinkReset, reached);
      3: go_down_further();
      1: ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable);
      2: command_phy(StatusDisabled);
      2: raise_link_error();
      2: command_phy(StatusLinkError);
    endcase
  endtask

  // PHY has decided to leave LinkReset before the Adapter requests
  // Disabled, and only leaves it later
  local task go_down_further();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    state_status_e reached;
    phy.ends_itself_percent = 0;
    phy.link_down_time = $urandom_range(AGREED_CLOCKS_MOST) * clock_period;
    request_state(RequestLinkReset, reached);
    if (reached != StatusLinkReset) return;
    fork
      request_state(RequestDisabled, reached);
      command_phy(StatusReset);
    join
  endtask
endclass
