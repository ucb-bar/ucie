// With RDI in Reset the Protocol Layer requests LinkReset and soon after that
// Disabled. RDI follows the first request at once, late, or as it is withdrawn,
// and has to end in Disabled each time
class adapter_changed_exit_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 4;
  localparam int unsigned CHANGES_MOST = 5;
  localparam int unsigned CLOCKS_MOST = 20;
  localparam int unsigned LATE_LEAST = 30;
  localparam int unsigned LATE_MOST = 80;

  `uvm_object_utils(adapter_changed_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    repeat (ROUNDS) begin
      change_mind();
      repeat ($urandom_range(CHANGES_MOST)) begin
        go_back_to_reset();
        change_mind();
      end
      phy.holds_start = 0;
      settle();
      phy.holds_start = 1;
      clock_reset_vif.apply_reset();
    end
    phy.holds_start = 0;
    settle();
  endtask

  local task change_mind();
    layer_link_status phy_link = p_sequencer.rdi_sequencer.link;
    state_status_e reached;
    choose_reaction();
    fork
      begin
        state_status_e overtaken;
        request_state(RequestLinkReset, overtaken);
      end
    join_none
    wait (phy_link.request === RequestLinkReset);
    repeat ($urandom_range(CLOCKS_MOST, 1)) @(posedge clock_reset_vif.clock);
    request_state(RequestDisabled, reached);
    wait fork;
    phy_link.wait_for_status(StatusDisabled);
  endtask

  // Time that RDI takes for a request, from the next one on
  local function void choose_reaction();
    random_delay delay = p_sequencer.rdi_sequencer.cfg.transition_delay;
    randcase
      1: delay.set_range(0, 0);
      3: delay.set_range(0, CLOCKS_MOST);
      1: delay.set_range(LATE_LEAST, LATE_MOST);
    endcase
  endfunction

  // Request for Active that is withdrawn at once, as no training may start
  // yet
  local task go_back_to_reset();
    fork
      begin
        state_status_e overtaken;
        request_state(RequestActive, overtaken);
      end
    join_none
    wait (p_sequencer.rdi_sequencer.link.status === StatusReset &&
          p_sequencer.fdi_sequencer.link.status === StatusReset);
  endtask
endclass
