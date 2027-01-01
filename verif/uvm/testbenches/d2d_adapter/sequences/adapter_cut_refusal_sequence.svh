// Link ends while requests with the opcodes of the management interface are
// in flight to the registers
class adapter_cut_refusal_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 60;

  // Limit in clocks. A request takes about ten to the registers
  localparam int unsigned END_MOST = 60;

  `uvm_object_utils(adapter_cut_refusal_sequence)

  function new(string name = "adapter_cut_refusal_sequence");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      fork
        send_requests();
        begin
          wait_clocks(scale_to_sideband($urandom_range(END_MOST)));
          end_link();
        end
      join
    end
    settle();
  endtask

  local task send_requests();
    management_request_sequence traffic =
        management_request_sequence::type_id::create("traffic");
    if (!traffic.randomize()) `uvm_fatal("RANDOMIZE", "register accesses")
    traffic.start(p_sequencer.remote_sequencer, this);
  endtask

  local task end_link();
    if (p_sequencer.rdi_sequencer.link.status != StatusActive) return;
    randcase
      2: command_phy(StatusLinkError);
      1: command_phy(StatusLinkReset);
      1: reset_link(1);
    endcase
  endtask
endclass
