// Request of software waits until the remote returns a credit, which
// arrives in a register request of the remote
class adapter_credit_in_request_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 6;
  localparam int unsigned REMOTE_CREDITS = 4;
  localparam int unsigned WAIT_LEAST = 60;
  localparam int unsigned WAIT_MOST = 200;

  localparam string CREDIT_CAME = "request_leaves_with_credit_of_request";

  local bit has_ended;

  `uvm_object_utils(adapter_credit_in_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    sideband_config remote = p_sequencer.remote_sequencer.cfg;
    situation_log::expect_one(CREDIT_CAME);

    // Each access has to be answered, as its credit wouldn't be returned
    // otherwise
    remote.silent_percent = 0;
    repeat (ROUNDS) begin
      settle();
      remote.withholds_credits = 1;
      repeat (REMOTE_CREDITS) send_good_access();
      has_ended = 0;
      fork
        begin
          send_good_access();
          has_ended = 1;
        end
        wait_for_request();
        begin
          wait_clocks($urandom_range(WAIT_MOST, WAIT_LEAST));
          read_register();
        end
      join
      remote.withholds_credits = 0;
    end
    settle();
  endtask

  local task wait_for_request();
    mailbox #(sideband_packet) heard = p_sequencer.remote_sequencer.listen();
    bit has_credit = 0;
    fork begin
      fork
        forever begin
          sideband_packet packet;
          heard.get(packet);
          if (!is_register_request(packet.opcode)) continue;
          if (packet.direction == SidebandDirectionFromRemote)
            has_credit |= packet.credit_return;
          else begin
            if (has_credit) situation_log::note(CREDIT_CAME);
            break;
          end
        end
        wait (has_ended);
      join_any
      disable fork;
    end join
    p_sequencer.remote_sequencer.stop_listening(heard);
  endtask

  local task read_register();
    sideband_register_sequence access =
        sideband_register_sequence::type_id::create("access");
    if (!access.randomize() with {accesses == 1;})
      `uvm_fatal("randomize", "register access")
    access.only_reads = 1;
    access.start(p_sequencer.remote_sequencer, this);
  endtask
endclass
