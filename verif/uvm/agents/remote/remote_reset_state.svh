// Waits for a trigger to train. The design's sideband pattern is one, and the
// remote's own software may be another
class remote_reset_state extends remote_state;
  realtime residency_minimum;

  // Minimum time of the spec. Only a silence of this length indicates to
  // the design that the data of the last header is missing, so this time isn't
  // shortened like the others
  localparam realtime TRUE_RESIDENCY = 4ms;

  // Test that breaks the link may hold the remote in this state
  bit is_held;

  `uvm_object_utils(remote_reset_state)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task run(output training_state_e next);
    transmitter.stop_responding();
    receiver.stop_judging();
    messages.forget_received();
    status.forget();
    #(residency_minimum);
    if (!messages.power.is_on() && messages.power.is_between_parts &&
        residency_minimum < TRUE_RESIDENCY)
      #(TRUE_RESIDENCY - residency_minimum);
    wait (!is_held);
    fork
      begin
        fork
          wait (messages.patterns_seen >=
                remote_sbinit_state::PATTERNS_TO_DETECT);
          begin
            // Test may change this setting while the remote is in RESET
            wait (choices.starts_training);
            wait_for(choices.start_delay);
          end
        join_any
        disable fork;
      end
    join
    wait (!is_held);
    next = StateSbInit;
  endtask
endclass
