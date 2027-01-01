// Models the remote's Adapter behind the PHY model. It passes the events of RDI
// to the state machine of the remote, and has the PHY model carry out the
// results
class remote_adapter_model extends uvm_component implements adapter_watcher;
  // Messages that cross a link that is present
  uvm_analysis_port #(sideband_packet) packet_port;

  sideband_adapter_partner partner;

  // Set by the environment before the run
  adapter_link_state link;
  sideband_sequencer messages;
  sideband_link_checker link_checker;
  layer_sequencer phy;
  layer_permission permission;

  localparam int unsigned LATE_DATA_MOST = 200;
  localparam int unsigned EXIT_DELAY_MOST = 500;

  // Remote's Adapter takes RDI down as soon as its own FDI has entered the
  // state, so a compliant one takes much less than a timeout. A test may
  // increase this
  int unsigned exit_delay_most = EXIT_DELAY_MOST;

  // Link was lost, and RDI doesn't show it yet. An answer of either die may
  // be in flight until RDI is down or a new link is present
  local bit has_old_requests;

  `uvm_component_utils(remote_adapter_model)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_port = new("packet_port", this);
    partner = sideband_adapter_partner::type_id::create("partner");
  endfunction

  virtual function void restart();
    lose_link();
  endfunction

  function void limit_exit_delay(realtime timeout);
    if (timeout != 0 && timeout / 2 < EXIT_DELAY_MOST * 1ns)
      exit_delay_most = int'(timeout / 2 / 1ns);
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (!is_active(link.rdi)) permission.sends_data = 0;
    if (is_active(link.rdi)) begin
      if (!is_active(from)) partner.enter_rdi_active();
    end else if (is_link_down(link.rdi)) begin
      if (!link.has_new_link()) lose_link();
    end
    else partner.leave_rdi_active();
  endfunction

  virtual function void note_rdi_event(layer_event item);

    // Training may also end without a link
    if (item.kind == LayerEventResetStarted ||
        item.kind inside {LayerEventTrainingChanged, LayerEventPresenceChanged} &&
        !link.has_link) begin
      if (item.kind != LayerEventResetStarted && !is_link_down(link.rdi)) begin
        partner.restart();
        has_old_requests = 1;
      end else lose_link();
    end else if (has_old_requests && link.has_link) forget_requests();
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (link.was_lost(packet)) begin
      if (packet.direction == SidebandDirectionToRemote &&
          packet.message == SidebandMsgLinkMgmtAdapter0ReqDisable &&
          link.rdi == StatusLinkReset)
        fork
          follow_late_disable();
        join_none
      return;
    end
    packet_port.write(packet);
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
  endfunction

  virtual function void note_fdi_event(layer_event item);
  endfunction

  virtual function void note_register_event(adapter_register_event item);
  endfunction

  virtual function void note_rdi_word(layer_flit word);
  endfunction

  virtual function void note_fdi_word(layer_flit word);
  endfunction

  local function void lose_link();
    partner.restart();
    forget_requests();
  endfunction

  local function void forget_requests();
    has_old_requests = 0;
    messages.release_all();
    link_checker.start_anew();
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      allow_data();
      follow_exits();
    join
  endtask

  // Remote sends data while its own side is in Active. Its last words may
  // arrive after its messages, as long as RDI is up
  local task allow_data();
    forever begin
      permission.sends_data = 0;
      partner.wait_for_active();
      permission.sends_data = 1;
      `uvm_info("data_open", $sformatf("RDI %s", status_name(link.rdi)),
                UVM_HIGH)
      partner.wait_for_exit();
      #($urandom_range(LATE_DATA_MOST) * 1ns);
    end
  endtask

  // Remote's PHY enters the state that both Adapters agreed on, before or
  // after ours
  local task follow_exits();
    forever begin
      partner.wait_for_agreed_exit();
      if (partner.exit_wait_clocks != 0) wait_for_our_side();
      #((partner.exit_hold_clocks + $urandom_range(exit_delay_most)) * 1ns);
      if (is_active(phy.link.status)) take_down();
      partner.wait_for_new_link();
    end
  endtask

  // Adapter that also waits for RDI would never leave, so this wait has an
  // end
  local task wait_for_our_side();
    fork begin
      fork
        wait (phy.link.request inside {RequestLinkReset, RequestDisabled} ||
              !is_active(phy.link.status));
        #(partner.exit_wait_clocks * 1ns);
      join_any
      disable fork;
    end join
  endtask

  // LinkReset doesn't satisfy a request for Disabled that was in flight as RDI
  // entered LinkReset. The remote continues to Disabled, and no answer follows
  // any more
  local task follow_late_disable();
    layer_command_sequence exit =
        layer_command_sequence::type_id::create("late_exit");
    #($urandom_range(exit_delay_most) * 1ns);
    if (phy.link.status != StatusLinkReset || phy.link.is_training ||
        phy.link.is_present) return;
    situation_log::note("remote_followed_late_disable");
    exit.target = StatusDisabled;
    exit.start(phy);
  endtask

  local task take_down();
    layer_command_sequence exit =
        layer_command_sequence::type_id::create("exit");
    if (partner.get_exit() == sideband_adapter_partner::ExitNone) return;
    exit.target =
        partner.get_exit() == sideband_adapter_partner::ExitToDisabled
            ? StatusDisabled : StatusLinkReset;
    exit.start(phy);
  endtask
endclass
