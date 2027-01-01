// Software resets the controller while the link is busy, and the link comes up
// again with registers that kept their values
class register_controller_reset_sequence extends register_base_sequence;
  typedef enum int {MomentInMailboxAccess, MomentInRetrain, MomentWithWords,
                MomentInLinkError, MomentAtAnyTime} moment_e;

  rand moment_e moments[];
  constraint a_few_resets_c {
    moments.size() inside {[4:7]};
    MomentWithWords inside {moments};
    MomentInLinkError inside {moments};
  }

  // Longer than all the steps during that LinkError
  localparam int unsigned LONG_ERROR_CLOCKS = 2000;

  // Set by the test
  virtual fdi_if fdi_vif;
  realtime reaction_time;

  // Adapter has flops in three clock domains, and software holds the reset
  // for far longer than any of them needs
  localparam int unsigned RESET_CLOCKS_LEAST = 4;
  localparam int unsigned RESET_CLOCKS_MOST = 20;
  localparam int unsigned ACCESS_CLOCKS_MOST = 200;
  localparam int unsigned RETRAIN_CLOCKS_MOST = 60;
  localparam int unsigned ANY_CLOCKS_MOST = 2000;
  localparam int unsigned WORD_CLOCKS_MOST = 60;
  localparam int unsigned ERROR_CLOCKS_MOST = 100;
  localparam int unsigned REMOTE_ACCESSES = 10;

  `uvm_object_utils(register_controller_reset_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("reset_with_word_on_offer");
    situation_log::expect_one("reset_in_cleared_link_error");
    foreach (moments[i]) begin
      settle();
      `uvm_info("moment", moments[i].name(), UVM_LOW)
      case (moments[i])
        MomentInMailboxAccess: reset_in_access();
        MomentInRetrain:       reset_in_retrain();
        MomentWithWords:       reset_with_words();
        MomentInLinkError:     reset_in_linkerror();
        default:               reset_after(ANY_CLOCKS_MOST);
      endcase
      settle();
      access_from_remote(REMOTE_ACCESSES, 1);
    end
    use_mailbox();
    settle();
  endtask

  // From the first write of the request until after its timeout
  local task reset_in_access();
    fork
      use_mailbox();
      reset_after(ACCESS_CLOCKS_MOST);
    join
  endtask

  // Adapter stores no word, so a waiting word waits in front of FDI. It has
  // to be dropped with the link, and all words of the new link have to arrive
  local task reset_with_words();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned usual = phy.ready_percent;

    // PHY that accepts no word leaves one on offer
    if ($urandom_range(1)) phy.ready_percent = 0;
    fork
      exchange_words();
      reset_after(WORD_CLOCKS_MOST);
    join
    phy.ready_percent = usual;
    settle();
    exchange_words();
  endtask

  // Before RDI follows the request, or while it is in Retrain
  local task reset_in_retrain();
    adapter_register_item item = adapter_register_item::type_id::create("item");
    if (!item.randomize() with {operation == AdapterRegisterOperationRetrain;})
      `uvm_fatal("randomize", "software's Retrain")
    fork
      begin
        start_item(item, -1, p_sequencer.register_sequencer);
        finish_item(item);
      end
      begin
        if ($urandom_range(1))
          p_sequencer.rdi_sequencer.link.wait_for_status(StatusRetrain);
        reset_after(RETRAIN_CLOCKS_MOST);
      end
    join
  endtask

  // Software has cleared the error already. The link stays in LinkError until
  // the reset, which is no new error
  local task reset_in_linkerror();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned usual_clocks = phy.linkerror_residency;
    word_t errors = ALL_ERRORS;
    word_t status;
    phy.linkerror_residency = LONG_ERROR_CLOCKS;
    take_link_down();
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusLinkError);
    #(2 * reaction_time);
    access(1, model.uncorrectable_status.get_address(), errors);
    reset_after(ERROR_CLOCKS_MOST);
    phy.linkerror_residency = usual_clocks;
    situation_log::note("reset_in_cleared_link_error");
    access(0, model.uncorrectable_status.get_address(), status);
  endtask

  local task reset_after(int unsigned clocks_most);
    int unsigned clocks = $urandom_range(RESET_CLOCKS_MOST,
                                         RESET_CLOCKS_LEAST);
    repeat ($urandom_range(clocks_most)) @(posedge clock_reset_vif.clock);
    `uvm_info("reset", $sformatf("%0d clocks, RDI in %s", clocks,
                                 status_name(p_sequencer.rdi_sequencer.link.status)),
              UVM_LOW)
    if (fdi_vif.lp_irdy === 1 && fdi_vif.lp_valid === 1 &&
        fdi_vif.pl_trdy === 0 && fdi_vif.pl_state_sts === StatusActive)
      situation_log::note("reset_with_word_on_offer");
    clock_reset_vif.apply_controller_reset(clocks);
  endtask
endclass
