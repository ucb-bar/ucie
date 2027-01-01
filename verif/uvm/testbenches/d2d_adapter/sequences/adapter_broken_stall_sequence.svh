// Stall on one interface or both with an error. The Protocol Layer or the PHY
// withdraws its level early, or the Protocol Layer delays the Adapter for
// longer than its timeout. The link has to work again after each
class adapter_broken_stall_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned BREAK_PERCENT = 30;
  localparam int unsigned REST_CLOCKS = 200;
  localparam int unsigned SILENCES_MOST = 3;

  // Timeout of the Adapter, in clocks
  int unsigned timeout;

  `uvm_object_utils(adapter_broken_stall_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      fork
        if ($urandom_range(1)) exchange_words();
      join_none
      randcase
        2: begin
          p_sequencer.fdi_sequencer.cfg.breaks_stall_percent = BREAK_PERCENT;
          leave_active();
        end
        2: begin
          p_sequencer.rdi_sequencer.cfg.breaks_stall_percent = BREAK_PERCENT;
          leave_active();
        end
        1: keep_adapter_waiting();
      endcase
      #($urandom_range(REST_CLOCKS) * 1ns);
      p_sequencer.fdi_sequencer.cfg.breaks_stall_percent = 0;
      p_sequencer.rdi_sequencer.cfg.breaks_stall_percent = 0;
    end
    settle();
  endtask

  local task leave_active();
    state_status_e reached;
    randcase
      1: stall_only();
      1: act_as_software(AdapterRegisterOperationRetrain);
      1: request_state(RequestLinkReset, reached);
      1: request_state(RequestRetrain, reached);
      1: command_phy(StatusRetrain);
      1: command_phy(StatusLinkReset);
    endcase
  endtask

  local task stall_only();
    layer_stall_sequence stall = layer_stall_sequence::type_id::create("stall");
    stall.start(p_sequencer.rdi_sequencer, this);
  endtask

  local task keep_adapter_waiting();
    random_delay delay = p_sequencer.fdi_sequencer.cfg.acknowledge_delay;
    int unsigned shortest = delay.minimum;
    int unsigned longest = delay.maximum;
    delay.set_range(timeout / 2, SILENCES_MOST * timeout);
    leave_active();
    delay.set_range(shortest, longest);
  endtask
endclass
