// Software changes one request, as a level or as a pulse
class protocol_user_request_sequence extends uvm_sequence #(protocol_user_item);
  rand user_request_e request;
  rand bit level;
  rand int unsigned clocks;
  constraint for_good_by_default_c { soft clocks == 0; }

  `uvm_object_utils(protocol_user_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    protocol_user_item item = protocol_user_item::type_id::create("item");
    start_item(item);
    if (!item.randomize() with {operation == UserOperationSetRequest;
                                request == local::request;
                                level == local::level;
                                clocks == local::clocks;})
      `uvm_fatal("randomize", "request")
    finish_item(item);
    item.wait_finished();
  endtask
endclass
