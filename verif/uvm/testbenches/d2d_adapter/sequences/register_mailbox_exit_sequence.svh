// Case of adapter_mailbox_exit_sequence, with software that polls the
// mailbox
class register_mailbox_exit_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 8;
  localparam int unsigned HEAD_START_MOST = 400;
  localparam int unsigned NEVER_ANSWERS = 100;

  `uvm_object_utils(register_mailbox_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    for (int i = 0; i < ROUNDS && !mailbox_is_stuck; i++) begin
      settle();
      lose_link();
    end
    settle();
  endtask

  local task lose_link();
    int unsigned usual_silence = p_sequencer.remote_sequencer.cfg.silent_percent;
    p_sequencer.remote_sequencer.cfg.silent_percent = NEVER_ANSWERS;
    fork
      use_mailbox(1, 1);
      begin
        @triggered;
        #($urandom_range(HEAD_START_MOST) * 1ns);
        leave();
      end
    join
    p_sequencer.remote_sequencer.cfg.silent_percent = usual_silence;
  endtask

  // Mostly Disabled, requested by either die
  local task leave();
    state_status_e reached;
    randcase
      2: request_state(RequestDisabled, reached);
      2: if (layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status))
           ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable);
      1: request_state(RequestLinkReset, reached);
      1: take_link_down();
    endcase
  endtask
endclass
