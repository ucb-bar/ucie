class early_message_sequence extends sideband_base_sequence;
  bit [15:0] number;

  `uvm_object_utils(early_message_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    sideband_packet packet = make_message(SidebandMsgVendorDefined, number);
    packet.set_fixed_route(SidebandLayerAdapter, 3'b100 | SidebandLayerAdapter);
    send_packet(packet);
  endtask
endclass

// Local Adapter sends messages in RESET, in SBINIT and directly after it.
// No compliant Adapter does this before Active, but a credit for the old link
// may be late. The PHY may drop messages that arrive before the end of SBINIT,
// and has to forward all others. The remote ignores a vendor-defined message
class early_message_test extends link_up_test;
  localparam int unsigned EPISODES = 12;
  localparam int unsigned IN_RESET_MOST = 2;
  localparam int unsigned PAUSE_NS_MOST = 500;

  // After the end of SBINIT, so that some messages arrive in the first cycle
  // after it
  localparam int unsigned BEHIND = 3;
  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;

  local bit [15:0] sent;
  local exit_watch watch;

  `uvm_component_utils(early_message_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EPISODES) begin
      env.training_ends.may_fail_trainings = 1;
      end_link();
      env.training_ends.may_fail_trainings = 0;
      watch.start_over();
      wait (control_vif.link_state === RESET_CODE);
      repeat ($urandom_range(IN_RESET_MOST)) send_message();
      fork
        bring_up_link();
        send_around_sbinit();
      join
      exchange_data();
    end
  endtask

  // Last response of SBINIT follows a few packets after the first request
  // for its end. From there on the messages are sent without a gap
  local task send_around_sbinit();
    wait (control_vif.link_state === SBINIT_CODE);
    #($urandom_range(PAUSE_NS_MOST) * 1ns);
    send_message();
    while (!watch.has_answered(SidebandMsgSbInitDoneResp) &&
           !watch.was_asked(SidebandMsgSbInitDoneResp)) @(control_vif.cb);
    while (control_vif.link_state === SBINIT_CODE) send_message();
    repeat (BEHIND) send_message();
  endtask

  local task send_message();
    early_message_sequence message =
        early_message_sequence::type_id::create("message");
    message.number = sent++;
    message.start(env.adapter_messages.bus.sequencer);
  endtask
endclass
