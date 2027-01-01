// Sends requests and returns each answer to the sequence that sent the request.
// Up to `max_outstanding` requests are open at once, each with a separate
// source ID.
class tl_host_driver extends uvm_driver #(tl_seq_item);
  tl_agent_cfg cfg;

  local tl_seq_item          waiting      [logic [TL_SRC_W-1:0]];
  local logic [TL_SRC_W-1:0] free_sources [$];

  `uvm_component_utils(tl_host_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    for (int i = 0; i < cfg.max_outstanding; i++) free_sources.push_back(i);
    idle();
    @(negedge cfg.tl_vif.reset);
    fork
      send_requests();
      collect_answers();
    join
  endtask

  local task idle();
    cfg.tl_vif.host_cb.a_valid   <= 1'b0;
    cfg.tl_vif.host_cb.a_opcode  <= '0;
    cfg.tl_vif.host_cb.a_size    <= '0;
    cfg.tl_vif.host_cb.a_source  <= '0;
    cfg.tl_vif.host_cb.a_address <= '0;
    cfg.tl_vif.host_cb.a_mask    <= '0;
    cfg.tl_vif.host_cb.a_data    <= '0;
    cfg.tl_vif.host_cb.d_ready   <= 1'b1;
  endtask

  // Takes a new request only at a clock edge. If it were driven between edges,
  // it would reach the wires one edge late, and the ready of the edge before
  // would be taken as its acceptance.
  local task send_requests();
    tl_seq_item item;
    @(cfg.tl_vif.host_cb);
    forever begin
      item = null;
      if (free_sources.size() > 0) seq_item_port.try_next_item(item);
      if (item == null) @(cfg.tl_vif.host_cb);
      else begin
        send(item);
        seq_item_port.item_done();
      end
    end
  endtask

  local task send(tl_seq_item item);
    item.source = free_sources.pop_front();
    waiting[item.source] = item;
    repeat (item.gap) @(cfg.tl_vif.host_cb);
    cfg.tl_vif.host_cb.a_valid   <= 1'b1;
    cfg.tl_vif.host_cb.a_opcode  <= item.opcode;
    cfg.tl_vif.host_cb.a_size    <= item.size;
    cfg.tl_vif.host_cb.a_source  <= item.source;
    cfg.tl_vif.host_cb.a_address <= item.address;
    cfg.tl_vif.host_cb.a_mask    <= item.mask;
    cfg.tl_vif.host_cb.a_data    <= item.data;
    do @(cfg.tl_vif.host_cb); while (cfg.tl_vif.host_cb.a_ready !== 1'b1);
    cfg.tl_vif.host_cb.a_valid <= 1'b0;
  endtask

  local task collect_answers();
    tl_seq_item rsp;
    logic [TL_SRC_W-1:0] source;
    forever begin
      @(cfg.tl_vif.host_cb);
      if (cfg.tl_vif.host_cb.d_valid !== 1'b1) continue;
      source = cfg.tl_vif.host_cb.d_source;

      // The monitor reports an unrequested answer
      if (!waiting.exists(source)) continue;
      $cast(rsp, waiting[source].clone());
      rsp.set_id_info(waiting[source]);
      rsp.rsp_data = cfg.tl_vif.host_cb.d_data;
      rsp.denied   = cfg.tl_vif.host_cb.d_denied;
      rsp.corrupt  = cfg.tl_vif.host_cb.d_corrupt;
      waiting.delete(source);
      free_sources.push_back(source);
      seq_item_port.put_response(rsp);
    end
  endtask
endclass
