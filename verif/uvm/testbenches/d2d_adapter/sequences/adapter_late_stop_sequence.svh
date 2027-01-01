// Protocol Layer still has its receiver open for the old link when RDI is
// up for the next one. The Adapter requests no link before FDI has followed, so
// the remote has to end the next link as well. RDI may pass through Active for
// that without a request
class adapter_late_stop_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned REST_CLOCKS = 200;
  localparam int unsigned USUAL_ANSWER = 10;
  localparam int unsigned ALWAYS = 100;

  // Next training has ended by then, however long the PHY takes for it
  localparam int unsigned TRAINING_MOST = 100;
  localparam int unsigned STAY_MOST = 60;
  localparam int unsigned HOLD_LEAST = 400;
  localparam int unsigned HOLD_MOST = 2500;

  held_stall_protocol_driver driver;

  `uvm_object_utils(adapter_late_stop_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    phy.training_delay.set_range(0, TRAINING_MOST);
    phy.early_training_percent = ALWAYS;
    phy.linkreset_ends_itself_percent = ALWAYS;
    situation_log::expect_one("next_link_ends_under_old_fdi");
    settle();
    repeat (ROUNDS) begin
      int unsigned hold = $urandom_range(HOLD_MOST, HOLD_LEAST);
      #($urandom_range(REST_CLOCKS) * 1ns);
      phy.transition_delay.set_range(0, $urandom_range(STAY_MOST));
      driver.receiver_delay.set_range(hold, hold);
      command_phy(StatusLinkReset);
      wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
      if ($urandom_range(1))
        fork
          change_mind();
        join_none
      end_next_link();
      driver.wait_for_shut_receiver();
      driver.receiver_delay.set_range(0, USUAL_ANSWER);
      settle();
    end
  endtask

  // In LinkReset the command would lead directly to Disabled
  local task end_next_link();
    fork begin
      fork
        wait (p_sequencer.rdi_sequencer.link.status === StatusReset);
        #(HOLD_MOST * 1ns);
      join_any
      disable fork;
    end join
    if (p_sequencer.rdi_sequencer.link.status !== StatusReset) return;
    if (layer_types_pkg::is_active(p_sequencer.fdi_sequencer.link.status))
      situation_log::note("next_link_ends_under_old_fdi");
    command_phy($urandom_range(1) ? StatusLinkReset : StatusDisabled, 1);
  endtask

  // Protocol Layer may change its request before it has stopped
  local task change_mind();
    fdi_state_sequence change = fdi_state_sequence::type_id::create("change");
    state_request_e goal;
    if (!std::randomize(goal) with {
          goal inside {RequestActive, RequestRetrain, RequestLinkReset,
                       RequestDisabled};
        }) `uvm_fatal("randomize", "goal")
    change.goal = goal;
    #($urandom_range(REST_CLOCKS) * 1ns);
    change.start(p_sequencer.fdi_sequencer, this);
  endtask
endclass
