// Link carries data until one side requests another state or fails
class remote_active_state extends remote_state;
  remote_rdi_partner rdi;
  sideband_adapter_partner adapter;
  remote_recalibration recalibration;

  `uvm_object_utils(remote_active_state)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task run(output training_state_e next);
    transmitter.park_by_turns(1);
    adapter.enter_rdi_active();
    rdi.wait_for_exit();
    adapter.leave_rdi_active();
    recalibration.stop_pattern();
    transmitter.park_by_turns(0);
    next = rdi.exit_message == SidebandMsgLinkMgmtRdiRspRetrain ? StatePhyRetrain
                                                       : StateTrainError;
  endtask
endclass
