// Lanes are trained. Both Adapters move RDI to Active over the sideband,
// and the scramblers restart for the data
class remote_linkinit_state extends remote_state;
  remote_rdi_partner rdi;
  data_lane_monitor data_monitor;

  `uvm_object_utils(remote_linkinit_state)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task run(output training_state_e next);
    bit is_up;
    transmitter.drive(1, 1, 1, 1);
    transmitter.restart_scrambler();
    receiver.stop_judging();

    // Design may enter ACTIVE first and send data immediately
    data_monitor.start_watching(status.receive_map,
                                status.receives_quarter_rate());
    messages.forget_all_but({SidebandMsgTrainErrorEntryReq});
    rdi.start_bring_up();
    rdi.wait_for_link(is_up);
    next = is_up ? StateActive : StateTrainError;
  endtask
endclass
