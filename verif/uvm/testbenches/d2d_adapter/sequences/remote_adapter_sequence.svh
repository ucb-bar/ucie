// Requests that the remote's Adapter sends on its own, until stop is called
class remote_adapter_sequence extends sideband_base_sequence;
  sideband_adapter_partner partner;
  int unsigned sleep_most = 4000;

  // State of RDI. In Retrain the remote may still request an exit
  layer_link_status rdi;

  local bit is_stopped;

  `uvm_object_utils(remote_adapter_sequence)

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
      if (partner.is_in_active()) act();
      else if (rdi.status === StatusRetrain) leave();
    end
  endtask

  local task act();
    randcase
      4: leave();
      2: ask($urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqL1
                               : SidebandMsgLinkMgmtAdapter0ReqL2);
      1: ask(SidebandMsgParityFeatureReq);
    endcase
  endtask

  local function void leave();
    void'(partner.request_exit($urandom_range(1)
        ? sideband_adapter_partner::ExitToLinkReset
        : sideband_adapter_partner::ExitToDisabled));
  endfunction

  local task ask(sideband_msg_e message);
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    request.message = message;
    request.start(p_sequencer, this);
  endtask
endclass
