// The remote requests L1 or L2 on each clock around the end of a Retrain. FDI
// enters Active only after its stall handshake, which the Protocol Layer holds
// until the handshake with the remote is over and the sideband is free. Each
// round corrects the start of its request by the error of the round before
class adapter_refusal_moment_sequence extends adapter_base_sequence;
  localparam int FARTHEST = 6;

  // Slow transmit clock moves the end of the stall by some clocks
  localparam int unsigned TRIES_MOST = 200;

  // From RDI in Active to the end of the stall. The handshake with the remote
  // takes less
  localparam int STALL_CLOCKS = 40;

  // From the end of the stall to Active. An entry that takes longer waited for a
  // slow remote and says nothing about the next one
  localparam int unsigned ENTRY_CLOCKS_MOST = 8;

  // Set by the test
  refusal_moment_watch watch;

  held_stall_protocol_driver driver;

  // Remote may repeat a refused request after this time
  int unsigned pause_clocks;

  local int wait_before = STALL_CLOCKS;
  local bit was_slow;

  `uvm_object_utils(adapter_refusal_moment_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    for (int moment = -FARTHEST; moment <= FARTHEST; moment++) begin
      place(SidebandMsgLinkMgmtAdapter0ReqL1, "l1", moment);
      place(SidebandMsgLinkMgmtAdapter0ReqL2, "l2", moment);
    end
    settle();
  endtask

  local task place(sideband_msg_e request, string name, int moment);
    string side = "after";
    string scene;
    if (moment < 0) side = "before";
    scene = $sformatf("%s_%0d_clocks_%s_active", name,
                      moment < 0 ? -moment : moment, side);
    situation_log::expect_one(scene);
    repeat (TRIES_MOST) begin
      int error;
      ask_after_retrain(request);
      error = moment - watch.clocks_after_entry();
      if (error == 0) begin
        situation_log::note(scene);
        return;
      end
      if (!was_slow) wait_before += error;
      if (wait_before < 0) wait_before = 0;
    end
    `uvm_error("stimulus", {"expected the moment ", scene, ", actual none"})
  endtask

  // Request and the end of the stall have their own times
  local task ask_after_retrain(sideband_msg_e request);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    command_phy(StatusRetrain);
    rdi.wait_for_status(StatusRetrain);
    driver.wait_for_stall();
    driver.hold_answer(1, 1);
    fdi.wait_for_status(StatusRetrain);
    rdi.wait_for_status(StatusActive);
    fork
      begin
        wait_clocks(STALL_CLOCKS);
        driver.hold_answer(1, 0);
        wait_clocks(ENTRY_CLOCKS_MOST);
        was_slow = fdi.status !== StatusActive;
        fdi.wait_for_status(StatusActive);
      end
      begin
        wait_clocks(wait_before);
        ask_remote(request);
      end
    join
    wait_clocks(pause_clocks);
  endtask
endclass
