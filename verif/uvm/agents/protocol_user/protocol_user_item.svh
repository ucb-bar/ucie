typedef enum int {
  UserOperationSendWord,
  UserOperationSetRequest,
  UserOperationSetEnables
} user_operation_e;

// One operation of the driver. The driver finishes the item handshake
// immediately, so a sequence that needs the end of the operation calls
// wait_finished().
class protocol_user_item extends uvm_sequence_item;
  rand user_operation_e operation;
  rand bit [WORD_BITS-1:0] word;

  // New level of the request. A pulse lasts for the given number of clocks,
  // and 0 means permanently.
  rand user_request_e request;
  rand bit level;
  rand int unsigned clocks;

  rand report_enables_s enables;

  // Reset ended the operation early
  bit was_aborted;

  local uvm_event finished;

  constraint for_good_by_default_c { soft clocks == 0; }

  `uvm_object_utils(protocol_user_item)

  function new(string name = "");
    super.new(name);
    finished = new("finished");
  endfunction

  function void finish(bit aborted = 0);
    was_aborted = aborted;
    finished.trigger();
  endfunction

  task wait_finished();
    finished.wait_on();
  endtask

  virtual function string convert2string();
    case (operation)
      UserOperationSendWord:   return $sformatf("%s 0x%016h", operation.name(), word[63:0]);
      UserOperationSetRequest: return $sformatf("%s %s to 0b%0b for %0d clocks",
                                    operation.name(), request.name(), level,
                                    clocks);
      default:     return $sformatf("%s 0b%03b", operation.name(), enables);
    endcase
  endfunction
endclass
