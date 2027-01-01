// Software starts a mailbox access, and the link goes down or trains again at
// one of three moments. The request waits for a credit, it leaves in these
// clocks, or its answer arrives. The PHY may still deliver answers of the old
// link then. The next access, on the next link, still has to get its own answer
class adapter_lost_request_sequence extends adapter_base_sequence;
  typedef enum int {MomentWaitForCredit, MomentRequestLeaves, MomentRequestAnswered} moment_e;
  typedef enum int {EndPhyFails, EndPhyInLinkReset, EndPhyInDisabled,
                EndRemoteRequest, EndSoftwareResets} end_e;

  localparam int unsigned ROUNDS = 12;

  // Round takes about 60 us, so with these extra rounds the test ends after
  // 3.2 ms at most
  localparam int unsigned EXTRA_ROUNDS = 40;

  // Request appears on RDI within a few clocks, and its beats take a few more
  localparam int unsigned LEAVING_CLOCKS = 24;
  localparam int unsigned WAITING_CLOCKS = 80;

  // Link reset clears the mailbox at once. The request is sent within a few
  // clocks, so the reset can fall into any step of the access
  localparam int unsigned RESET_CLOCKS = 6;
  localparam int unsigned RESET_MOST = 20;
  localparam int unsigned OLD_ANSWERS_MOST = 6;

  // Answer has a header and up to 64 bits of data. The state follows its
  // command by a clock, and an extra round aims at the last beats
  localparam int unsigned ANSWER_PHASES = 128 / verif_cfg_pkg::NC;
  localparam int unsigned ANSWER_CLOCKS = ANSWER_PHASES + 2;
  localparam int unsigned EXTRA_ANSWER_CLOCKS = ANSWER_PHASES - 3;

  // Longer than the timeout of an access
  localparam realtime PATIENCE = 20us;
  int unsigned timeout_cycles;

  // Set by the test
  virtual rdi_if rdi_vif;

  // Written by a thread that may run on after the round that started it
  local bit is_over = 1;
  local int unsigned rounds_played;

  // In an extra round the link only has to end during the answer
  local bit is_extra;

  `uvm_object_utils(adapter_lost_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) play_round("");
    finish_scene("answer_behind_lost_link");
  endtask

  protected virtual function int unsigned extra_rounds_most();
    return EXTRA_ROUNDS;
  endfunction

  // Access that stays open has already failed and would only fail again
  protected virtual task play_round(string scene);
    if (!is_over) return;
    settle();
    is_extra = scene != "";
    lose_request(is_extra ? MomentRequestAnswered : moment_e'(rounds_played % 3));
    rounds_played++;
    start_on_new_link();
    settle();
    use_mailbox();
  endtask

  // Software doesn't wait for the link and retries continuously. So one of its
  // triggers falls into the first clocks of Active
  local task start_on_new_link();
    bit is_up = 0;
    fork
      begin
        settle();
        is_up = 1;
      end
      while (!is_up) use_mailbox($urandom_range(3));
    join
  endtask

  local task lose_request(moment_e moment);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    end_e ending;

    // Without a credit on RDI the request can't leave, and neither can the
    // answer to an exit request of the remote. LinkError is entered without a
    // handshake, so it can follow the answer at any distance
    if (!std::randomize(ending) with {
          moment == MomentWaitForCredit -> ending != EndRemoteRequest;
          moment == MomentRequestLeaves -> ending dist {EndSoftwareResets := 4,
                                               [EndPhyFails:EndRemoteRequest] := 1};
          moment == MomentRequestAnswered -> ending dist {EndPhyFails := 4,
                                                EndPhyInLinkReset := 1,
                                                EndPhyInDisabled := 1};
          is_extra -> ending == EndPhyFails;})
      `uvm_fatal("randomize", "ending")
    if (moment == MomentWaitForCredit) begin
      phy.withholds_credits = 1;
      while (p_sequencer.rdi_sequencer.link.credits_owed < phy.lower_config_credits)
        use_mailbox();
    end
    `uvm_info("lost_request", $sformatf("%s, %s", moment.name(),
                                        ending.name()), UVM_LOW)
    is_over = 0;
    fork
      begin
        use_mailbox();
        is_over = 1;
      end
    join_none
    if (moment == MomentRequestLeaves && ending == EndSoftwareResets)
      wait_clocks($urandom_range(RESET_CLOCKS));
    else wait_for(moment);
    leave(ending);
    fork begin
      fork
        wait (is_over);
        #(PATIENCE + timeout_cycles * 1ns);
      join_any
      disable fork;
    end join
    if (!is_over)
      `uvm_error("access_kept_open",
                 "expected the access over with the link, actual still open")
    repeat ($urandom_range(OLD_ANSWERS_MOST)) hand_over_old_answer();
    phy.withholds_credits = 0;
  endtask

  local task wait_for(moment_e moment);
    int unsigned longest;
    case (moment)
      MomentWaitForCredit: longest = WAITING_CLOCKS;
      MomentRequestLeaves: longest = LEAVING_CLOCKS;
      default:             longest = is_extra ? EXTRA_ANSWER_CLOCKS : ANSWER_CLOCKS;
    endcase
    if (moment == MomentRequestAnswered) begin
      wait_for_phase(0);
      wait_for_phase(1);
    end
    wait_clocks($urandom_range(longest));
  endtask

  // Access may end before either packet appears
  local task wait_for_phase(bit is_of_remote);
    do @(rdi_vif.monitor_cb);
    while (!is_over &&
           (is_of_remote ? rdi_vif.monitor_cb.pins.pl_cfg_vld
                         : rdi_vif.monitor_cb.pins.lp_cfg_vld) !== 1);
  endtask

  local task leave(end_e ending);
    case (ending)
      EndPhyFails:       command_phy(StatusLinkError);
      EndPhyInLinkReset: command_phy(StatusLinkReset);
      EndPhyInDisabled:  command_phy(StatusDisabled);
      EndRemoteRequest:  ask_remote(SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
      default:           reset_link($urandom_range(RESET_MOST, 1));
    endcase
  endtask

  // Tag may belong to the lost request or to the next one
  local task hand_over_old_answer();
    layer_link_status link = p_sequencer.rdi_sequencer.link;
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    if (link.is_present || link.is_training || !is_link_down(link.status))
      return;
    carrier.packet = sideband_packet::type_id::create("old_answer");
    if (!carrier.packet.randomize() with {
          location == SidebandLocationRdi;
          opcode inside {SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                         SidebandOpcodeCompletionWith64Data};
          status == SidebandStatusSuccessfulCompletion;
          source == SidebandLayerAdapter;})
      `uvm_fatal("randomize", "old answer")
    carrier.packet.destination = REMOTE_DESTINATION;
    carrier.packet.set_route();
    carrier.is_from_old_link = 1;
    `uvm_info("old_answer", carrier.packet.convert2string(), UVM_LOW)
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask

  local task use_mailbox(int unsigned pause = 0);
    mailbox_access access = mailbox_access::type_id::create("access");
    start_item(access, -1, p_sequencer.mailbox_sequencer);
    if (!access.randomize() with {flaw == MailboxFlawNone; gap == pause;})
      `uvm_fatal("randomize", "mailbox access")
    finish_item(access);
  endtask
endclass
