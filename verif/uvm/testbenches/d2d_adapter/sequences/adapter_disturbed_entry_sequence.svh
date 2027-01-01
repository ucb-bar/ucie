// RDI leaves Active again in the clocks in which the two Adapters agree on
// Active and FDI follows, on a new link or after a Retrain
class adapter_disturbed_entry_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 30;

  // About the length of the handshake for Active
  localparam int unsigned DELAY_MOST = 60;

  // Clocks from the request of the remote until FDI follows
  localparam int unsigned STEP_MOST = 25;

  `uvm_object_utils(adapter_disturbed_entry_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("disturbed_before_fdi");
    situation_log::expect_one("disturbed_after_fdi");
    repeat (ROUNDS) begin
      settle();
      disturb_entry($urandom_range(1) ? StatusRetrain : StatusLinkError);
    end
    settle();
  endtask

  local task disturb_entry(state_status_e disturbance);
    layer_link_status link = p_sequencer.rdi_sequencer.link;
    if ($urandom_range(1)) command_phy(StatusRetrain);
    else take_link_down();
    fork
      begin
        state_status_e reached;
        request_state(RequestActive, reached);
      end
    join_none
    wait_for_moment(link);
    if (link.status inside {StatusActive, StatusReset}) begin
      situation_log::note(is_link_down(p_sequencer.fdi_sequencer.link.status)
                              ? "disturbed_before_fdi" : "disturbed_after_fdi");
      command_phy(disturbance);
      `uvm_info("disturbed", $sformatf(
          "%s with FDI in %s", layer_types_pkg::status_name(disturbance),
          layer_types_pkg::status_name(p_sequencer.fdi_sequencer.link.status)),
          UVM_MEDIUM)
    end
    wait fork;
  endtask

  // Command from before RDI is up waits, and the PHY stalls as RDI enters
  // Active
  local task wait_for_moment(layer_link_status link);
    randcase
      1: return;
      2: begin
        link.wait_for_status(StatusActive);
        #($urandom_range(DELAY_MOST) * 1ns);
      end
      3: begin
        link.wait_for_status(StatusActive);
        while (!p_sequencer.partner.has_asked_for_active() &&
               link.status == StatusActive) #1ns;
        #($urandom_range(STEP_MOST) * 1ns);
      end
    endcase
  endtask
endclass
