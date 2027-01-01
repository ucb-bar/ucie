// PHY that doesn't raise pl_trdy after a stall until it has sampled lp_irdy,
// which the spec permits. With separate clocks for the data the Adapter gives
// no such hint, so RDI makes no progress until the PHY raises pl_trdy without
// it. This shows the limit that docs/assumptions.md names for the PHY. With one
// clock the traffic continues
class adapter_waiting_phy_sequence extends adapter_lone_stall_sequence;
  localparam int unsigned STALLS = 4;

  `uvm_object_utils(adapter_waiting_phy_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (STALLS) stall_and_wait();
    settle();
    exchange_words();
    settle();
  endtask

  local task stall_and_wait();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    bit goes_on;
    phy.waits_for_hint = 1;
    stall_only();
    fork
      exchange_words();
    join_none
    wait_for_stall_end(goes_on);
    if (goes_on == phy.has_separate_clocks)
      `uvm_error("limit_not_as_named", $sformatf(
          "expected the link to %s without pl_trdy, actual the other way",
          goes_on ? "stand still" : "go on"))
    phy.waits_for_hint = 0;
    wait_for_stall_end(goes_on);
    if (!goes_on)
      `uvm_error("limit_not_as_named",
                 "expected the link to go on with pl_trdy, actual it stands")
    wait fork;
  endtask
endclass
