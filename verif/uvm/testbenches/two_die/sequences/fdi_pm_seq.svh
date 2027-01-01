// Protocol Layer that requests power management repeatedly. It has to wait
// for the answer, and request ACTIVE before the next request. A retrain can
// overtake the request or follow the refusal, and both end the request.
class fdi_pm_seq extends uvm_sequence #(fdi_item);
  int unsigned rounds = 20;

  // Longest pause between two rounds
  int unsigned max_rest_ns = 3000;

  // Time limit for the return to ACTIVE, which includes a retrain
  realtime     limit = 20us;

  local fdi_state_e last_status;

  `uvm_object_utils(fdi_pm_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    repeat (rounds) begin
      ask($urandom_range(1) ? FdiStateL1 : FdiStateL2, '{FdiStatePmnak, FdiStateRetrain});
      if (last_status != FdiStateRetrain)
        ask(FdiStateActive, '{FdiStateActive, FdiStateRetrain});

      // FDI only leaves Retrain when the request changes from none to ACTIVE
      if (last_status == FdiStateRetrain) begin
        ask(FdiStateReset, '{FdiStateRetrain});
        ask(FdiStateActive, '{FdiStateActive});
      end

      // Without an answer to wait for, the pins return to the design, which has
      // to follow a retrain during the pause
      ask(FdiStateActive, '{});
      #($urandom_range(max_rest_ns) * 1ns);
    end
  endtask

  protected task ask(fdi_state_e request, fdi_state_e answers [$]);
    fdi_item item = fdi_item::type_id::create("item");
    start_item(item);
    item.request = request;
    item.answers = answers;
    item.limit   = limit;
    finish_item(item);
    last_status = item.status;
    if (answers.size() > 0 && !item.answered)
      `uvm_error("pm_stuck", $sformatf(
        "expected %s after a request for %s, FDI is still in %s after %0.1f us",
        answers[0].name(), request.name(), item.status.name(),
        item.took / 1us))
  endtask
endclass
