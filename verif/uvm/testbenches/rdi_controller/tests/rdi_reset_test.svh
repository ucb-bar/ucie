// Applies a Domain Reset during random activity, including open handshakes.
// Some resets occur when our LinkError request has just been sent, and some
// while the Adapter still has to acknowledge a stall. The link must work again
// after each reset
class rdi_reset_test extends rdi_controller_test;
  localparam int unsigned RESETS = 6;
  localparam int unsigned SPACING_MOST = 5000;
  localparam int unsigned SETTLING = 3;
  localparam int unsigned FEW_CLOCKS = 4;

  local bit are_resets_over;

  `uvm_component_utils(rdi_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("reset_in_open_stall");
    fork
      super.run_stimulus();
      repeat (RESETS) begin
        randcase
          1: wait_for_failure();
          1: wait_for_stall();
          1: #($urandom_range(SPACING_MOST) * CLOCK_PERIOD);
        endcase
        if (!are_resets_over) clock_reset_vif.apply_reset();
      end
    join
  endtask

  // Reset follows directly behind the request or some clocks later. Without
  // a stall it occurs at the end of the time limit
  local task wait_for_stall();
    #($urandom_range(SPACING_MOST) * CLOCK_PERIOD);
    fork begin
      fork
        begin
          wait (!env.m_rdi_agent.link.asks_for_stall);
          wait (env.m_rdi_agent.link.asks_for_stall);
          repeat ($urandom_range(FEW_CLOCKS)) @(posedge clock_reset_vif.clock);
          if (env.m_rdi_agent.link.asks_for_stall)
            situation_log::note("reset_in_open_stall");
        end
        #(SPACING_MOST * CLOCK_PERIOD);
      join_any
      disable fork;
    end join
  endtask

  // Remote responds within a few clocks. Without a failure the reset occurs
  // at the end of the time limit
  local task wait_for_failure();
    mailbox #(sideband_packet) heard = env.m_remote_agent.sequencer.listen();
    fork begin
      fork
        begin
          sideband_packet packet;
          do heard.get(packet);
          while (packet.direction != SidebandDirectionToRemote ||
                 packet.message != SidebandMsgLinkMgmtRdiReqLinkError);
        end
        #(SPACING_MOST * CLOCK_PERIOD);
      join_any
      disable fork;
    end join
    env.m_remote_agent.sequencer.stop_listening(heard);
  endtask

  // Reset may have removed the Adapter's last request. A remote that requests
  // Active would then wait for an Adapter without a request
  protected virtual task finish_adapter();
    rdi_state_sequence wake_up = rdi_state_sequence::type_id::create("wake_up");
    wake_up.goal = RequestActive;

    // Last reset may start in this same clock
    are_resets_over = 1;
    repeat (SETTLING) @(posedge clock_reset_vif.clock);
    wait (clock_reset_vif.reset === 0);
    repeat (SETTLING) @(posedge clock_reset_vif.clock);
    while (env.m_rdi_agent.link.request != RequestActive)
      wake_up.start(env.m_rdi_agent.sequencer);
  endtask
endclass
