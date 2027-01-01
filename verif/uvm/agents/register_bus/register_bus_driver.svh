class register_bus_driver extends uvm_driver #(register_bus_item);
  virtual register_bus_if register_bus_vif;

  localparam int unsigned RESPONSE_WAIT_MOST = 3;

  `uvm_component_utils(register_bus_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_phase(uvm_phase phase);
    go_idle();
    forever begin
      seq_item_port.get_next_item(req);
      `uvm_info("item", req.convert2string(), UVM_HIGH)
      wait_for_reset_exit();
      fork begin
        fork
          if (req.is_doubled) access_twice(req);
          else access(req);
          wait_for_reset();
        join_any
        disable fork;
      end join
      go_idle();
      seq_item_port.item_done();
    end
  endtask

  local function void go_idle();
    register_bus_vif.driver_cb.a_valid <= 0;
    register_bus_vif.driver_cb.a <= '0;
    register_bus_vif.driver_cb.d_ready <= 0;
  endfunction

  // Access that a reset ends counts as denied
  local task wait_for_reset();
    do @(register_bus_vif.driver_cb); while (register_bus_vif.driver_cb.reset === 0);
    req.is_denied = 1;
  endtask

  local task wait_for_reset_exit();
    do @(register_bus_vif.driver_cb); while (register_bus_vif.driver_cb.reset !== 0);
  endtask

  local task access(register_bus_item item);
    register_bus_vif.driver_cb.a <= make_request(item);
    register_bus_vif.driver_cb.a_valid <= 1;
    do @(register_bus_vif.driver_cb); while (register_bus_vif.driver_cb.a_ready !== 1);
    register_bus_vif.driver_cb.a_valid <= 0;
    repeat ($urandom_range(RESPONSE_WAIT_MOST)) @(register_bus_vif.driver_cb);
    register_bus_vif.driver_cb.d_ready <= 1;
    do @(register_bus_vif.driver_cb); while (register_bus_vif.driver_cb.d_valid !== 1);
    item.is_denied = register_bus_vif.driver_cb.d.denied;
    if (!item.is_write) item.data = register_bus_vif.driver_cb.d.data;
  endtask

  // Responses follow back-to-back, and the first one may arrive in the same
  // clock as its request
  local task access_twice(register_bus_item item);
    register_bus_vif.driver_cb.a <= make_request(item);
    register_bus_vif.driver_cb.a_valid <= 1;
    register_bus_vif.driver_cb.d_ready <= 1;
    fork
      begin
        repeat (2)
          do @(register_bus_vif.driver_cb); while (register_bus_vif.driver_cb.a_ready !== 1);
        register_bus_vif.driver_cb.a_valid <= 0;
      end
      begin
        item.is_denied = 0;
        repeat (2) begin
          do @(register_bus_vif.driver_cb); while (register_bus_vif.driver_cb.d_valid !== 1);
          item.is_denied |= register_bus_vif.driver_cb.d.denied;
        end
      end
    join
  endtask

  local function register_bus_request_s make_request(register_bus_item item);
    register_bus_request_s request = '0;
    request.opcode = !item.is_write ? RequestOpcodeRead :
                     item.byte_enable == '1 ? RequestOpcodeWriteWholeWord
                                            : RequestOpcodeWriteSomeBytes;
    request.size = WORD_SIZE;
    request.address = item.address;
    request.mask = item.byte_enable;
    if (item.is_write) request.data = item.data;
    return request;
  endfunction
endclass
