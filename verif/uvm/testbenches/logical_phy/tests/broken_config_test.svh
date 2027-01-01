// One packet of the local Adapter with a wrong parity bit
class broken_config_sequence extends sideband_base_sequence;
  sideband_packet packet;

  `uvm_object_utils(broken_config_sequence)

  function new(string name = "");
    super.new(name);
    packet = sideband_packet::type_id::create("packet");
  endfunction

  function void draw();
    if (!packet.randomize() with {
          location == SidebandLocationRdi;
          opcode == SidebandOpcodeMessageWithoutData -> message != SidebandMsgNopCrd;})
      `uvm_fatal("randomize_failed", "packet")
    packet.credit_return = 0;
    packet.set_route();
    packet.error = carries_data(packet.opcode) && $urandom_range(1) ?
                   SidebandErrorBadDataParity : SidebandErrorBadControlParity;
  endfunction

  virtual task body();
    send_packet(packet);
  endtask
endclass

// Configuration bus of RDI delivers a packet with wrong parity to the
// design's PHY. "All Receivers associated with RDI and FDI must check received
// messages for data or control parity errors, and these errors must be mapped
// to Uncorrectable Internal Errors (UIE) and transition RDI to LinkError
// state." The packet may arrive in Active, during a training or without a link.
// The next link operates normally
class broken_config_test extends link_up_test;
  localparam int unsigned EPISODES = 6;
  localparam int unsigned PLACES = 3;
  localparam realtime REFUSALS_OVER = 1us;

  // Spec defines no time for this, so the limit belongs to the testbench
  // and isn't a requirement for the design. The packet takes four cycles of
  // RDI, and the transition to LinkError needs no response of the remote, so
  // the longest wait is for lp_clk_ack and lp_stallack of the local Adapter
  localparam realtime LONGEST_TO_LINKERROR = 1us;

  typedef enum int {ConfigErrorInActive, ConfigErrorInTraining,
      ConfigErrorInReset} config_error_place_e;

  local virtual rdi_if rdi_vif;
  local int unsigned errors_seen;
  local int unsigned longest_clocks;

  `uvm_component_utils(broken_config_test)

  covergroup errors with function sample(config_error_place_e place, sideband_packet packet);
    option.per_instance = 1;
    option.comment = "packets of the local Adapter with wrong parity";
    in_place: coverpoint place;
    kind: coverpoint packet.error {
      bins kinds[] = {SidebandErrorBadControlParity, SidebandErrorBadDataParity};
    }
    form: coverpoint {is_message(packet.opcode), is_completion(packet.opcode)} {
      bins request = {2'b00};
      bins completion = {2'b01};
      bins message = {2'b10};
    }
    all: cross in_place, kind, form;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    errors = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
    cfg.adapter_messages.error_injection_enabled = 1;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
    expected_fault_catcher::allow("sideband_packet_control_parity", "",
                               "*.env.adapter.monitor.packet_checker");
    expected_fault_catcher::allow("sideband_packet_data_parity", "",
                               "*.env.adapter.monitor.packet_checker");
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      go_to(config_error_place_e'(i % PLACES));
      send_corrupted_packet(config_error_place_e'(i % PLACES));
      wait (env.remote.status.state == StateReset);
      #(REFUSALS_OVER);
      env.adapter_messages.bus.sequencer.release_all();
      bring_up_link();
      exchange_data();
    end
  endtask

  local task go_to(config_error_place_e place);
    training_state_e state = training_state_e'($urandom_range(
        32'(StateMbTrainLinkSpeed), 32'(StateMbInitParam)));
    if (place == ConfigErrorInActive) return;
    end_link();
    if (place == ConfigErrorInReset) return;
    start_training();
    wait (env.remote.status.state inside {state, StateActive});
  endtask

  local task send_corrupted_packet(config_error_place_e place);
    broken_config_sequence broken =
        broken_config_sequence::type_id::create("broken");
    int unsigned clocks_taken;
    broken.draw();
    errors.sample(place, broken.packet);
    `uvm_info("parity_error_injected", $sformatf("%s %s in %s", broken.packet.error.name(),
        broken.packet.opcode.name(), place.name()), UVM_LOW)
    broken.start(env.adapter_messages.bus.sequencer);
    fork
      begin
        fork
          while (rdi_vif.pl_state_sts !== StatusLinkError) begin
            @(rdi_vif.monitor_cb);
            clocks_taken++;
          end
          #(LONGEST_TO_LINKERROR);
        join_any
        disable fork;
      end
    join
    if (rdi_vif.pl_state_sts !== StatusLinkError)
      `uvm_error("config_parity_error_ends_link", $sformatf(
          "expected LinkError within %0t of %s in %s, actual %0d",
          LONGEST_TO_LINKERROR, broken.packet.error.name(), place.name(),
          rdi_vif.pl_state_sts))
    else begin
      errors_seen++;
      if (clocks_taken > longest_clocks) longest_clocks = clocks_taken;
    end
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("config_parity_error", $sformatf(
        "%0d ended in LinkError, the slowest after %0d clocks", errors_seen,
        longest_clocks), UVM_LOW)
  endfunction
endclass
