// After the link has trained, from Reset or in a Retrain, the remote requests
// LinkReset, Disabled or LinkError in place of Active. RDI must follow the
// request
class rdi_remote_exit_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 10;

  // From the request to the state. This includes only the Adapter's clock
  localparam realtime FOLLOW_LIMIT = 2us;

  `uvm_component_utils(rdi_remote_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (ROUNDS) begin
      ask_adapter_for(RequestActive);
      env.m_rdi_agent.link.wait_for_status(StatusActive);

      // From LinkReset the next training starts in Reset
      ask_adapter_for($urandom_range(1) ? RequestRetrain : RequestLinkReset);
      partner.exit_request = pick_exit();
      fork
        ask_adapter_for(RequestActive);
        follow(partner.exit_request);
      join
    end
    #DRAIN_TIME;
  endtask

  local function sideband_msg_e pick_exit();
    randcase
      1: return SidebandMsgLinkMgmtRdiReqLinkReset;
      1: return SidebandMsgLinkMgmtRdiReqDisable;
      1: return SidebandMsgLinkMgmtRdiReqLinkError;
    endcase
  endfunction

  local function state_status_e goal_of(sideband_msg_e request);
    case (request)
      SidebandMsgLinkMgmtRdiReqDisable:   return StatusDisabled;
      SidebandMsgLinkMgmtRdiReqLinkReset: return StatusLinkReset;
      default:                            return StatusLinkError;
    endcase
  endfunction

  local task follow(sideband_msg_e request);
    state_status_e goal = goal_of(request);

    // Includes the delay of the remote before it sends the request
    realtime limit = FOLLOW_LIMIT +
                     remote_cfg.response_delay.maximum * CLOCK_PERIOD;
    wait (partner.exit_request == SidebandMsgUndefined);
    fork begin
      fork
        env.m_rdi_agent.link.wait_for_status(goal);
        begin
          #limit;
          `uvm_error("not_followed", $sformatf(
              "expected %s after %s, actual %s", status_name(goal),
              request.name(), status_name(env.m_rdi_agent.link.status)))
        end
      join_any
      disable fork;
    end join
  endtask
endclass
