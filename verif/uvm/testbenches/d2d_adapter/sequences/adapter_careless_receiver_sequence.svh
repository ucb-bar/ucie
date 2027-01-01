// lp_rx_active_sts pulses to the wrong level in Active, LinkReset and Disabled.
// No word is in flight then, as the spec doesn't define what happens to it. The
// link still has to work afterwards
class adapter_careless_receiver_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 15;
  localparam int unsigned WRONG_CLOCKS_MOST = 12;

  careless_receiver_driver driver;

  `uvm_object_utils(adapter_careless_receiver_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    state_status_e states[] = '{StatusActive, StatusLinkReset,
                                StatusDisabled};
    foreach (states[i]) situation_log::expect_one(scene_in(states[i]));
    settle();
    for (int unsigned i = 0; i < ROUNDS; i++) begin
      pulse_in(states[i % states.size()]);
      settle();
    end
  endtask

  local task pulse_in(state_status_e status);
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    state_status_e reached;
    if (status == StatusLinkReset) request_state(RequestLinkReset, reached);
    if (status == StatusDisabled) request_state(RequestDisabled, reached);
    #QUIET_TIME;
    if (fdi.status != status || !driver.is_receiver_steady()) return;
    driver.answer_wrongly($urandom_range(WRONG_CLOCKS_MOST, 1));
    if (fdi.status == status) situation_log::note(scene_in(status));
  endtask

  local function string scene_in(state_status_e status);
    return {"receiver_wrong_in_", status.name()};
  endfunction
endclass
