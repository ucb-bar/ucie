typedef enum int {
  LayerOperationRequestState,
  LayerOperationRaiseLinkError,
  LayerOperationEnterState,
  LayerOperationReportError,
  LayerOperationSendData,
  LayerOperationSendConfig,
  LayerOperationHoldClock,
  LayerOperationInjectError,

  // For the Lower Layer, a stall without a change of state
  LayerOperationStallOnly,

  // For the Adapter on FDI, closes the Protocol Layer's receiver for some time
  LayerOperationReopenReceiver
} layer_operation_e;

typedef enum int {
  LayerReportedErrorCorrectable,
  LayerReportedErrorNonfatal,
  LayerReportedErrorCorrectableAndNonfatal,
  LayerReportedErrorFraming,
  LayerReportedErrorTraining
} layer_reported_error_e;

// One operation for a driver. The driver accepts it at once and handles several
// kinds in parallel, so a sequence that needs the result calls wait_finished().
class layer_seq_item extends uvm_sequence_item;
  rand layer_operation_e      operation;

  // For the Upper Layer, the state to reach. The driver selects the legal
  // requests on the way and brings the link back after an error.
  rand state_request_e        goal;

  // This item replaces an earlier request, even a request to go down that the
  // link has not started yet
  bit                         takes_back;

  // For the Lower Layer, a change of state without a request
  rand state_status_e         target;

  // Path from Reset to the target leads through Active without a request
  bit                         passes_active;
  rand layer_reported_error_e reported_error;
  rand byte unsigned          data[];
  rand int unsigned           clocks;
  sideband_packet             packet;

  // Packet belongs to a previous link and is never sent on the next one
  bit                         is_from_old_link;

  // Such a packet may still be sent while the next link trains
  bit                         outlasts_training_start;

  // Packet has to be on the bus when the Lower Layer enters Reset, with
  // this many phases remaining
  int unsigned                phases_in_reset;

  // For the Adapter on FDI, a word that the PHY marked with an error
  bit                         has_error;

  // Error from the PHY without a word
  bit                         is_error_alone;

  layer_error_e               error = LayerErrorNone;

  // State of the link when the item finished, and whether a reset or
  // LinkError ended it early
  state_status_e              final_status;
  bit                         was_aborted;

  local uvm_event             finished;

  localparam int unsigned CLOCKS_MOST = 50;

  constraint few_clocks_c { clocks inside {[1:CLOCKS_MOST]}; }
  constraint data_only_for_flits_c { operation != LayerOperationSendData -> data.size() == 0; }

  // Reset is not a random target, as only a link that is down can enter it. A
  // sequence may set Reset directly.
  constraint lower_layer_targets_c {
    target inside {StatusRetrain, StatusLinkReset, StatusDisabled,
                   StatusLinkError};
  }

  `uvm_object_utils(layer_seq_item)

  function new(string name = "");
    super.new(name);
    finished = new("finished");
  endfunction

  function void finish(logic [3:0] status, bit aborted = 0);
    final_status = state_status_e'(status);
    was_aborted = aborted;
    finished.trigger();
  endfunction

  function bit is_finished();
    return finished.is_on();
  endfunction

  task wait_finished();
    finished.wait_on();
  endtask

  virtual function string convert2string();
    case (operation)
      LayerOperationRequestState: return $sformatf("%s %s", operation.name(), goal.name());
      LayerOperationEnterState:   return $sformatf("%s %s", operation.name(), target.name());
      LayerOperationReportError:
        return $sformatf("%s %s", operation.name(), reported_error.name());
      LayerOperationSendData:
        return $sformatf("%s %0d bytes", operation.name(), data.size());
      LayerOperationSendConfig:
        return $sformatf("%s %s", operation.name(), packet.convert2string());
      LayerOperationHoldClock:
        return $sformatf("%s %0d clocks", operation.name(), clocks);
      LayerOperationInjectError:
        return $sformatf("%s %s", operation.name(), error.name());
      default: return operation.name();
    endcase
  endfunction
endclass
