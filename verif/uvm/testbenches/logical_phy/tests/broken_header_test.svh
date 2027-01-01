// Header of the remote arrives with wrong parity, in a training or in Active.
// The Receiver can't rely on any field of it. Both dies still pass through
// LinkError and TRAINERROR with their messages, and neither has to wait for a
// time limit
class broken_header_test extends message_fault_test;
  // Two exchanges with the slowest responses of the remote
  localparam realtime LONGEST_END = 3us;

  // First episodes of a seed break the link in Active, each with another
  // message. 45 consecutive seeds cover all messages without data
  localparam int unsigned EPISODES_IN_ACTIVE = 4;
  localparam int unsigned MESSAGES = 178;

  local sideband_msg_e all_messages[$];
  local int unsigned episode;

  `uvm_component_utils(broken_header_test)

  covergroup corrupted_messages with function sample(int unsigned place);
    option.per_instance = 1;
    option.comment = "messages without data, by their place in the list";
    in_active: coverpoint place {
      bins places[] = {[0:MESSAGES - 1]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    if (breaks_all()) corrupted_messages = new();
  endfunction

  // Tests that extend this one select their own messages
  local function bit breaks_all();
    return get_type_name() == "broken_header_test";
  endfunction

  virtual task run_stimulus();
    sideband_message_table messages = sideband_message_table::get();
    sideband_msg_e message = message.first();
    repeat (message.num()) begin
      if (messages.is_known(message) &&
          !messages.describe(message).has_data && is_corrupted_in_this_state(message))
        all_messages.push_back(message);
      message = message.next();
    end
    `uvm_info("messages_summary", $sformatf("%0d without data", all_messages.size()),
              UVM_LOW)
    if (breaks_all() && all_messages.size() != MESSAGES)
      `uvm_error("messages_listed", $sformatf("expected %0d, actual %0d",
                                              MESSAGES, all_messages.size()))
    super.run_stimulus();
  endtask

  protected virtual function bit is_corrupted_in_this_state(sideband_msg_e message);
    return 1;
  endfunction

  protected virtual task run_episode();
    if (episode < EPISODES_IN_ACTIVE) break_in_active();
    else super.run_episode();
    if (episode == EPISODES_IN_ACTIVE && hides_packets()) hide_in_active();
    episode++;
  endtask

  protected virtual function message_fault_e draw_fault(training_state_e state);
    return state == StateLinkInit ? super.draw_fault(state) :
           $urandom_range(1) ? MessageFaultPacketInData : MessageFaultParityError;
  endfunction

  // One more link ends in Active, because of a packet within the data of
  // another one
  protected virtual function bit hides_packets();
    return 1;
  endfunction

  local task break_in_active();
    int unsigned turn = $get_initial_random_seed() * EPISODES_IN_ACTIVE +
                        episode;
    int unsigned place = turn % all_messages.size();
    int unsigned ended_before = env.training_ends.links_ended;
    end_in_active(MessageFaultParityError, all_messages[place]);
    if (breaks_all() && env.training_ends.links_ended > ended_before)
      corrupted_messages.sample(place);
  endtask

  local task hide_in_active();
    end_in_active(MessageFaultPacketInData, all_messages[0]);
  endtask

  local task end_in_active(message_fault_e fault, sideband_msg_e message);
    bit hides_packet = fault == MessageFaultPacketInData;
    int unsigned ended_before = env.training_ends.links_ended;
    realtime corruption_time;
    env.remote.messages.write_register();
    catcher.start_fault();
    spoiler.leaves_end_unanswered = 0;
    spoiler.note_fault(fault, StateActive, message);
    if (hides_packet) env.remote.messages.send_packet_in_data();
    else env.remote.messages.send_corrupted_message(message);
    corruption_time = $realtime;
    fork
      begin
        fork
          wait (env.training_ends.links_ended > ended_before);
          #(LONGEST_END);
        join_any
        disable fork;
      end
    join
    if (env.training_ends.links_ended == ended_before)
      `uvm_error("ends_without_delay", $sformatf(
          "expected the remote in TRAINERROR %0t after the broken header",
          LONGEST_END))
    else
      `uvm_info("link_error_episode", $sformatf("%s in ACTIVE, ended after %0t: %s",
          spoiler.fault.name(), $realtime - corruption_time,
          hides_packet ? "a packet" : message.name()), UVM_LOW)
    bring_up_link();
    exchange_data();
    env.remote.messages.write_register();
    #(forwarding_checker::LONGEST_TRANSFER);
  endtask
endclass
