// Remote has more open register requests than credits, and the registers
// accept none. So some requests still wait in front of the Adapter's request
// slots as RDI enters Active or as the link fails. The link still has to come
// up and work again
class adapter_extra_request_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned CLOCKS_HELD = 20;

  // Set by the test
  register_target_driver registers;

  `uvm_object_utils(adapter_extra_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("extra_requests_as_link_starts");
    situation_log::expect_one("extra_requests_as_link_fails");
    settle();
    repeat (ROUNDS) begin
      registers.holds_requests = 1;
      if ($urandom_range(1)) start_link();
      else fail_link();
      wait_clocks($urandom_range(CLOCKS_HELD));
      registers.holds_requests = 0;
      settle();
    end
  endtask

  local task start_link();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    state_status_e reached;
    request_state(RequestLinkReset, reached);
    wait (is_link_down(p_sequencer.fdi_sequencer.link.status));
    p_sequencer.rdi_sequencer.cfg.holds_training = 1;
    fork
      request_state(RequestActive, reached);
    join_none
    rdi.wait_for_training();
    send_requests();
    p_sequencer.rdi_sequencer.cfg.holds_training = 0;
    rdi.wait_for_status(StatusActive);
    situation_log::note("extra_requests_as_link_starts");
  endtask

  local task fail_link();
    send_requests();
    command_phy(StatusLinkError);
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusLinkError);
    situation_log::note("extra_requests_as_link_fails");
  endtask

  local task send_requests();
    extra_request_sequence requests =
        extra_request_sequence::type_id::create("requests");
    requests.start(p_sequencer.rdi_sequencer, this);
  endtask
endclass
