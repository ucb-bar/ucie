// Retrains of the random remote, which may request a reduced width, a lower
// rate or another Retrain. Both sides have to agree on the result
class random_retrain_test extends random_link_test;
  localparam int unsigned RETRAINS = 4;
  localparam int unsigned PAUSE_NS_MOST = 1500;
  localparam int unsigned BAD_ROUTE_PERCENT = 15;

  `uvm_component_utils(random_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    routed_packet_sequence::allow_invalid_routes();
    super.run_stimulus();
    repeat (RETRAINS) begin
      fork
        send_both_ways();
        begin
          #($urandom_range(PAUSE_NS_MOST) * 1ns);
          env.remote.request_retrain();
          wait (env.remote.status.state == StatePhyRetrain);
          bring_up_link();
        end
      join
    end
    wait_for_arrival();
    if (happens(BAD_ROUTE_PERCENT)) end_with_invalid_route();
  endtask

  // Message or completion of the remote that has no route ends the link
  local task end_with_invalid_route();
    routed_packet_sequence invalid_route_sequence =
        routed_packet_sequence::type_id::create("bad");
    env.training_ends.may_fail_trainings = 1;
    invalid_route_sequence.draw(.is_from_above(0));
    env.remote.messages.spoiler.note_undefined_message();
    invalid_route_sequence.start(env.sideband.sequencer);
    wait (env.remote.status.state == StateReset);
    env.training_ends.may_fail_trainings = 0;
    bring_up_link();
    exchange_data();
  endtask
endclass
