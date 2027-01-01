// Remote reads registers while the PHY withholds every credit of the bus. A
// completion needs none, so the answers still have to leave
class adapter_unpaid_answer_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 5;

  `uvm_object_utils(adapter_unpaid_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("answer_without_credit");
    fork begin
      fork
        follow_answers();
        repeat (ROUNDS) begin
          settle();
          spend_credits();
          read_registers();
          let_go();
        end
      join_any
      disable fork;
    end join
    settle();
  endtask

  local task follow_answers();
    mailbox #(sideband_packet) heard = p_sequencer.remote_sequencer.listen();
    forever begin
      sideband_packet packet;
      heard.get(packet);
      if (packet.direction == SidebandDirectionToRemote &&
          is_completion(packet.opcode) &&
          p_sequencer.rdi_sequencer.link.credits_owed ==
              p_sequencer.rdi_sequencer.cfg.lower_config_credits)
        situation_log::note("answer_without_credit");
    end
  endtask

  local task read_registers();
    sideband_register_sequence traffic =
        sideband_register_sequence::type_id::create("traffic");
    if (!traffic.randomize()) `uvm_fatal("randomize", "register accesses")
    traffic.only_reads = 1;
    traffic.start(p_sequencer.remote_sequencer, this);
  endtask
endclass
