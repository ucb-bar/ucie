// Publishes each request when it is accepted, and the same item again when its
// answer arrives.
class tl_monitor extends uvm_monitor;
  virtual tl_if tl_vif;
  uvm_analysis_port #(tl_seq_item) request_ap;
  uvm_analysis_port #(tl_seq_item) response_ap;

  local tl_seq_item waiting [logic [TL_SRC_W-1:0]];

  `uvm_component_utils(tl_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    request_ap  = new("request_ap", this);
    response_ap = new("response_ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      @(tl_vif.mon_cb);
      if (tl_vif.reset !== 1'b0) begin
        waiting.delete();
        continue;
      end

      // Die may answer in the cycle in which it accepts a request. An answer
      // whose source has no open request therefore belongs to the request in
      // the same cycle
      if (answered() && waiting.exists(tl_vif.mon_cb.d_source)) begin
        collect_response();
        if (accepted()) collect_request();
      end else begin
        if (accepted()) collect_request();
        if (answered()) collect_response();
      end
    end
  endtask

  local function bit accepted();
    return tl_vif.mon_cb.a_valid === 1'b1 && tl_vif.mon_cb.a_ready === 1'b1;
  endfunction

  local function bit answered();
    return tl_vif.mon_cb.d_valid === 1'b1 && tl_vif.mon_cb.d_ready === 1'b1;
  endfunction

  local function void collect_request();
    tl_seq_item item = tl_seq_item::type_id::create("item");
    tl_seq_item seen;
    item.opcode     = tl_a_opcode_e'(tl_vif.mon_cb.a_opcode);
    item.address    = tl_vif.mon_cb.a_address;
    item.size       = tl_vif.mon_cb.a_size;
    item.mask       = tl_vif.mon_cb.a_mask;
    item.data       = tl_vif.mon_cb.a_data;
    item.source     = tl_vif.mon_cb.a_source;
    item.start_time = $realtime;
    if (waiting.exists(item.source))
      `uvm_error("tl_source", $sformatf(
        "request reuses source %0d before its answer", item.source))
    waiting[item.source] = item;
    `uvm_info("tl_req", item.convert2string(), UVM_HIGH)
    $cast(seen, item.clone());
    request_ap.write(seen);
  endfunction

  local function void collect_response();
    logic [TL_SRC_W-1:0] source = tl_vif.mon_cb.d_source;
    tl_seq_item item;
    if (!waiting.exists(source)) begin
      `uvm_error("tl_orphan", $sformatf(
        "answer for source %0d, which has no pending request", source))
      return;
    end
    item = waiting[source];
    waiting.delete(source);
    item.rsp_data = tl_vif.mon_cb.d_data;
    item.denied   = tl_vif.mon_cb.d_denied;
    item.corrupt  = tl_vif.mon_cb.d_corrupt;
    item.end_time = $realtime;
    `uvm_info("tl_rsp", item.convert2string(), UVM_HIGH)
    response_ap.write(item);
  endfunction
endclass
