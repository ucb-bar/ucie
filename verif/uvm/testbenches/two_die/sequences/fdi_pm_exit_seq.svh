// Protocol Layer that requests power management and keeps the request after
// PMNAK, until another event takes the link out of ACTIVE
class fdi_pm_exit_seq extends fdi_pm_seq;
  fdi_state_e way_out = FdiStateRetrain;

  // FDI has shown the remote's refusal
  bit         refused;

  `uvm_object_utils(fdi_pm_exit_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fdi_state_e request = $urandom_range(1) ? FdiStateL1 : FdiStateL2;
    ask(request, '{FdiStatePmnak});
    refused = 1;
    ask(request, '{way_out});
    ask(FdiStateReset, '{way_out, FdiStateReset});
    if (way_out == FdiStateRetrain) ask(FdiStateActive, '{FdiStateActive});

    // Without an answer to wait for, the pins return to the design
    ask(FdiStateActive, '{});
  endtask
endclass
