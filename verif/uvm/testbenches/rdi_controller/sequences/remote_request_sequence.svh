// Random state requests from the remote's Adapter and PHY, until `stop` is
// called
class remote_request_sequence extends sideband_base_sequence;
  sideband_rdi_partner rdi;
  int unsigned sleep_most = 4000;

  // Current RDI state. In Retrain the remote may still request a move down
  layer_link_status link;

  local bit is_stopped;

  `uvm_object_utils(remote_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  function void stop();
    is_stopped = 1;
  endfunction

  virtual task body();
    while (!is_stopped) begin
      #($urandom_range(sleep_most) * 1ns);
      if (is_stopped) return;
      if (rdi.is_in_active()) ask();
      else if (link.status === StatusRetrain) leave();
    end
  endtask

  local task leave();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    randcase
      1: request.message = SidebandMsgLinkMgmtRdiReqLinkReset;
      1: request.message = SidebandMsgLinkMgmtRdiReqDisable;
      1: request.message = SidebandMsgLinkMgmtRdiReqLinkError;
    endcase
    request.start(p_sequencer, this);
  endtask

  local task ask();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    randcase
      3: request.message = SidebandMsgLinkMgmtRdiReqRetrain;
      2: request.message = $urandom_range(1) ? SidebandMsgLinkMgmtRdiReqL1
                                             : SidebandMsgLinkMgmtRdiReqL2;
      1: request.message = SidebandMsgLinkMgmtRdiReqLinkReset;
      1: request.message = SidebandMsgLinkMgmtRdiReqDisable;
      1: request.message = SidebandMsgLinkMgmtRdiReqLinkError;
    endcase
    request.start(p_sequencer, this);
  endtask
endclass
