// Burst that is interrupted by a framing error, after which the Lower Layer
// retrains
class layer_spoiled_burst_sequence extends layer_data_sequence;
  rand int unsigned clocks_to_error;
  constraint within_the_burst_c { clocks_to_error inside {[1:20]}; }

  `uvm_object_utils(layer_spoiled_burst_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_seq_item error = make_item(LayerOperationReportError);
    error.reported_error = LayerReportedErrorFraming;
    fork
      super.body();
      begin
        #(clocks_to_error * 1ns);
        give(error);
        error.wait_finished();
      end
    join
  endtask
endclass
