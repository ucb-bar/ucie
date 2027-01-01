// Accesses of software and the error inputs next to the Adapter, until stop is
// called
class adapter_register_sequence extends
    uvm_sequence #(adapter_register_item);

  // State of the link of the Protocol Layer, as software acts on a running link
  layer_link_status link;
  int unsigned sleep_most = 4000;

  local bit is_stopped;

  `uvm_object_utils(adapter_register_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  function void stop();
    is_stopped = 1;
  endfunction

  virtual task body();
    while (!is_stopped) begin
      #($urandom_range(sleep_most) * 1ns);
      if (is_stopped || link.status != StatusActive) continue;
      req = adapter_register_item::type_id::create("req");
      start_item(req);
      if (!req.randomize() with {operation dist {
              AdapterRegisterOperationLinkReset := 1, AdapterRegisterOperationRetrain := 2,
              AdapterRegisterOperationReportCorrectableError := 1,
              AdapterRegisterOperationReportNonfatalError := 1};})
        `uvm_fatal("randomize", "register item")
      finish_item(req);
    end
  endtask
endclass
