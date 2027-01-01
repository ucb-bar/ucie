// One request of a Protocol Layer at its pins, without the delay of software.
// The request is held until the next one. Without a state to wait for, the pins
// return to the design.
class fdi_ask_seq extends uvm_sequence #(fdi_item);
  fdi_state_e wanted;
  fdi_state_e answers [$];
  realtime    limit = 2us;
  bit         answered;

  `uvm_object_utils(fdi_ask_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fdi_item item = fdi_item::type_id::create("item");
    start_item(item);
    item.request = wanted;
    item.answers = answers;
    item.limit   = limit;
    finish_item(item);
    answered = item.answered;
  endtask
endclass
