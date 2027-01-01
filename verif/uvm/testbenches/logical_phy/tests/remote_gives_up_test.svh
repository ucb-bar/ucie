// Remote ends a link that is up, about to come up, or in a Retrain with
// {TRAINERROR Entry req} and without a preceding RDI message, as after a
// timeout of LINKINIT or PHYRETRAIN. The design has to enter LinkError and
// respond, and the link comes up again
class remote_gives_up_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 6;

  // Shorter than the fastest LINKINIT
  localparam int unsigned DELAY_NS_MOST = 200;
  localparam realtime TIME_TO_LINKERROR = 3us;

  typedef enum int {RemoteTimeoutInLinkInit, RemoteTimeoutInActive,
      RemoteTimeoutInPhyRetrain} remote_timeout_state_e;

  local virtual rdi_if rdi_vif;
  local exit_watch watch;

  `uvm_component_utils(remote_gives_up_test)

  covergroup ends with function sample(remote_timeout_state_e way, bit has_traffic);
    option.per_instance = 1;
    option.comment = "TRAINERROR requested by the remote alone";
    from: coverpoint way;
    under_traffic: coverpoint has_traffic;
    all: cross from, under_traffic {
      ignore_bins none_then =
          !binsof(from) intersect {RemoteTimeoutInActive} &&
          binsof(under_traffic) intersect {1};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ends = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EPISODES) begin
      remote_timeout_state_e way;
      if (!std::randomize(way))
        `uvm_fatal("randomize_failed", "no legal value of way")
      case (way)
        RemoteTimeoutInActive:     end_active();
        RemoteTimeoutInPhyRetrain: end_retrain();
        default:                   end_linkinit();
      endcase
      bring_up_link();
      exchange_data();
    end
  endtask

  local task end_active();
    bit has_traffic = $urandom_range(1);
    wait (env.remote.status.state == StateActive &&
          rdi_vif.pl_state_sts === StatusActive);
    ends.sample(RemoteTimeoutInActive, has_traffic);
    fork
      begin
        if (has_traffic) fork
          exchange_data();
        join_none
        abandon_handshake();
        disable fork;
      end
    join

    // Data in transmission is lost with the link
    env.scoreboard.to_remote.forget();
    env.scoreboard.from_remote.forget();
  endtask

  local task end_retrain();
    ends.sample(RemoteTimeoutInPhyRetrain, 0);
    env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    abandon_handshake();
  endtask

  // New training, which the remote ends as soon as its LINKSPEED is complete
  local task end_linkinit();
    ends.sample(RemoteTimeoutInLinkInit, 0);
    end_link();
    fork
      begin
        fork
          bring_up_link();
        join_none
        wait (env.remote.status.state == StateLinkInit);
        abandon_handshake();
        disable fork;
      end
    join
  endtask

  local task abandon_handshake();
    #($urandom_range(DELAY_NS_MOST, 1) * 1ns);
    watch.start_over();
    -> env.remote.messages.spoiler.abandons_training;
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError);
          #(TIME_TO_LINKERROR);
        join_any
        disable fork;
      end
    join
    if (rdi_vif.pl_state_sts !== StatusLinkError)
      `uvm_error("remote_end_taken", $sformatf(
          "expected LinkError %0t after the remote gave up, actual %0h",
          TIME_TO_LINKERROR, rdi_vif.pl_state_sts))
    #(TIME_TO_LINKERROR);
    if (!watch.has_answered(SidebandMsgTrainErrorEntryResp))
      `uvm_error("remote_end_taken",
                 "expected {TRAINERROR Entry resp}, actual none")
  endtask
endclass
