// Reports one error on the pins of the Lower Layer
class layer_report_sequence extends layer_base_sequence;
  rand layer_reported_error_e reported_error;

  // Set if the link was in no state to report the error
  bit was_dropped;

  `uvm_object_utils(layer_report_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_seq_item item = make_item(LayerOperationReportError);
    item.reported_error = reported_error;
    give(item);
    item.wait_finished();
    was_dropped = item.was_aborted;
  endtask
endclass
