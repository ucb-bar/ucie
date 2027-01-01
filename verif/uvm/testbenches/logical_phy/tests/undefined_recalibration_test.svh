// Remote responds to the design's recalibration with an undefined value,
// which counts as a missing response. The result has to be the same as without
// one
class undefined_recalibration_test extends recalibration_timeout_test;
  `uvm_component_utils(undefined_recalibration_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    expected_fault_catcher::allow("sideband_packet_message_info_legal",
                               "*RECAL.track*resp*");
    env.remote.recalibration.answers_undefined = 1;
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.corrupted_messages.undefined_judged == 0)
      `uvm_error("undefined_values_sent",
                 "expected undefined responses, actual none")
  endfunction
endclass
