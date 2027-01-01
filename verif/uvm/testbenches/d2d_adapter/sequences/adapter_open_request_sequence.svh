// Base class for sequences in which a request is open while another event
// occurs on the link
virtual class adapter_open_request_sequence extends adapter_base_sequence;

  // Set by the test
  int unsigned timeout_cycles;
  realtime clock_period;

  local mailbox #(sideband_packet) heard;
  local int unsigned usual_minimum;
  local int unsigned usual_maximum;

  // Since the last call of watch_exit()
  protected bit fdi_has_left;
  protected bit rdi_has_left;

  function new(string name = "");
    super.new(name);
  endfunction

  protected function void listen_anew();
    if (heard != null) p_sequencer.remote_sequencer.stop_listening(heard);
    heard = p_sequencer.remote_sequencer.listen();
  endfunction

  // Since this sequence began to record the messages or last checked them
  protected function bit was_heard(sideband_direction_e direction,
                                   sideband_msg_e message);
    sideband_packet packet;
    was_heard = 0;
    while (heard.try_get(packet))
      was_heard |= packet.direction == direction && packet.message == message &&
                   !packet.is_stall();
  endfunction

  protected function bit take_heard(output sideband_packet packet);
    return heard.try_get(packet) != 0;
  endfunction

  protected function bit is_up(logic [3:0] status);
    return layer_types_pkg::is_active(status);
  endfunction

  // Exit may have ended, with FDI in Reset or even up again, before a step
  // checks for it. So this records the exit from now on
  protected task watch_exit();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    fdi_has_left = 0;
    rdi_has_left = 0;
    fork
      begin
        wait (is_link_down(fdi.status));
        fdi_has_left = 1;
      end
      begin
        wait (is_link_down(rdi.status));
        rdi_has_left = 1;
      end
    join_none
  endtask

  // Remote sent the message while its side was up, and the PHY still
  // delivers it. A message of the old link arrives whatever RDI does, and only
  // as RDI goes down
  protected task hand_over(sideband_msg_e message,
                           bit is_from_old_link = 0);
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {opcode == SidebandOpcodeMessageWithoutData;})
      `uvm_fatal("randomize", message.name())
    packet.set_message(message, 0);
    packet.location = SidebandLocationRdi;
    packet.destination = REMOTE_DESTINATION;
    packet.set_route();
    carrier.packet = packet;
    carrier.is_from_old_link = is_from_old_link;
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask

  // Starts the Active entry from Reset or from Retrain. The entry continues in
  // the background
  protected task begin_entry();
    listen_anew();
    if ($urandom_range(1)) take_link_down();
    else command_phy(StatusRetrain);
    ask_above(RequestActive);
  endtask

  protected task ask_above(state_request_e goal, bit takes_back = 0);
    fork
      begin
        fdi_state_sequence change =
            fdi_state_sequence::type_id::create("change");
        change.goal = goal;
        change.takes_back = takes_back;
        change.start(p_sequencer.fdi_sequencer, this);
      end
    join_none
  endtask

  // Counted from the message that was last waited for
  protected task wait_for_message(sideband_direction_e direction,
                                  sideband_msg_e message);
    sideband_packet packet;
    do heard.get(packet);
    while (packet.direction != direction || packet.message != message ||
           packet.is_stall());
  endtask

  // Our request and our answer for Active leave in either order
  protected task wait_for_both_sent();
    sideband_msg_e missing[$] = '{SidebandMsgLinkMgmtAdapter0ReqActive,
                                      SidebandMsgLinkMgmtAdapter0RspActive};
    sideband_packet packet;
    while (missing.size() != 0) begin
      heard.get(packet);
      if (packet.direction != SidebandDirectionToRemote || packet.is_stall()) continue;
      foreach (missing[i])
        if (missing[i] == packet.message) begin
          missing.delete(i);
          break;
        end
    end
  endtask

  protected function void withhold(sideband_msg_e message);
    p_sequencer.partner.withholds[message] = 1;
  endfunction

  // Sets the clocks that the PHY takes for each state change
  protected function void slow_phy(int unsigned clocks);
    random_delay transition = p_sequencer.rdi_sequencer.cfg.transition_delay;
    usual_minimum = transition.minimum;
    usual_maximum = transition.maximum;
    transition.set_range(clocks, clocks);
  endfunction

  protected function void hurry_phy();
    p_sequencer.rdi_sequencer.cfg.transition_delay.set_range(usual_minimum,
                                                   usual_maximum);
  endfunction

  protected function int unsigned share(int unsigned percent);
    return timeout_cycles * percent / 100;
  endfunction

  protected virtual function sideband_msg_e pick_exit();
    return $urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqLinkReset
                             : SidebandMsgLinkMgmtAdapter0ReqDisable;
  endfunction
endclass
