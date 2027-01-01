typedef enum int {
  AdapterRegisterOperationLinkReset,
  AdapterRegisterOperationRetrain,
  AdapterRegisterOperationReportCorrectableError,
  AdapterRegisterOperationReportNonfatalError
} adapter_register_operation_e;

// One request of software or the registers to the Adapter, held for some clocks
class adapter_register_item extends uvm_sequence_item;
  rand adapter_register_operation_e operation;
  rand int unsigned clocks;

  localparam int unsigned CLOCKS_MOST = 20;

  constraint pulse_or_level_c { clocks dist {1 := 1, [2:CLOCKS_MOST] :/ 1}; }

  `uvm_object_utils(adapter_register_item)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return $sformatf("%s for %0d clocks", operation.name(), clocks);
  endfunction
endclass
