// Protocol Layer got a refusal for a power management state and hasn't
// requested Active yet, as another event occurs on the link
class adapter_refused_sleep_sequence extends adapter_base_sequence;
  typedef enum int {HappeningPhyRetrains, HappeningPhyFails, HappeningPhyRequestsLinkReset,
                    HappeningPhyRequestsDisabled,
                HappeningRemoteRequestsLinkReset, HappeningRemoteRequestsDisabled,
                HappeningProtocolFails,
                HappeningRemoteSendsData, HappeningSoftwareRequestsRetrain,
                HappeningSoftwareResetsRegisters, HappeningProtocolUsesRegisters,
                HappeningResetComes, HappeningNothingHappens} happening_e;

  // Protocol Layer may have left the state before the event occurs
  localparam int unsigned TRIES_MOST = 12;
  localparam int unsigned CLOCKS_MOST = 60;
  localparam int unsigned RESET_CLOCKS_MOST = 12;

  // For a design with its registers, where a random write would change a
  // register and with it the expected values
  bit only_reads;

  `uvm_object_utils(adapter_refused_sleep_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    happening_e rows[$];
    happening_e row = row.first();
    repeat (row.num()) begin
      rows.push_back(row);
      situation_log::expect_one({"refused_sleep_", row.name()});
      row = row.next();
    end
    rows.shuffle();
    foreach (rows[i]) begin
      repeat (TRIES_MOST) begin
        bit was_in_time;
        settle();
        fork
          ask_for_sleep();
          disturb(rows[i], was_in_time);
        join
        if (was_in_time) break;
      end
    end
    settle();
  endtask

  local task ask_for_sleep();
    state_status_e reached;
    request_state($urandom_range(1) ? RequestL1 : RequestL2, reached);
  endtask

  // Link may fail or retrain for another reason before the refusal arrives
  local task disturb(happening_e happening, output bit was_in_time);
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    wait (fdi.status !== StatusActive || fdi.in_reset);
    if (fdi.status !== StatusActivePmnak) return;
    repeat ($urandom_range(CLOCKS_MOST)) @(posedge clock_reset_vif.clock);
    `uvm_info("disturbed", $sformatf("%s in %s", happening.name(),
                                     status_name(fdi.status)), UVM_LOW)
    was_in_time = fdi.status === StatusActivePmnak;
    if (was_in_time)
      situation_log::note({"refused_sleep_", happening.name()});
    case (happening)
      HappeningPhyRetrains:             command_phy(StatusRetrain);
      HappeningPhyFails:                command_phy(StatusLinkError);
      HappeningPhyRequestsLinkReset:    command_phy(StatusLinkReset);
      HappeningPhyRequestsDisabled:     command_phy(StatusDisabled);
      HappeningRemoteRequestsLinkReset: ask_remote(SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
      HappeningRemoteRequestsDisabled:  ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
      HappeningProtocolFails:           raise_link_error();
      HappeningRemoteSendsData:         send_burst(p_sequencer.rdi_sequencer);
      HappeningSoftwareRequestsRetrain: act_as_software(AdapterRegisterOperationRetrain);
      HappeningSoftwareResetsRegisters: act_as_software(AdapterRegisterOperationLinkReset);
      HappeningProtocolUsesRegisters:   use_registers();
      HappeningResetComes:
        clock_reset_vif.apply_reset($urandom_range(RESET_CLOCKS_MOST, 1));
      default: ;
    endcase
  endtask

  local task use_registers();
    sideband_register_sequence accesses =
        sideband_register_sequence::type_id::create("accesses");
    accesses.only_reads = only_reads;
    if (!accesses.randomize()) `uvm_fatal("randomize", "register accesses")
    accesses.start(p_sequencer.software_sequencer, this);
  endtask
endclass
