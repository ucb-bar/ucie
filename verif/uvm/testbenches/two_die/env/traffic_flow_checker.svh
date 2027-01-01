// Checks that traffic doesn't stop while the link is up. The scoreboard
// compares only arriving words, so words that never leave a die would only
// appear as a test that takes too long. This checker reports the die and the
// port that blocks.
class traffic_flow_checker extends uvm_component;
  typedef enum int {FlowWaitRequest, FlowWaitAnswer, FlowWaitRemoteDie} flow_wait_e;

  // Spec gives no time for this. Eight words in each direction take less
  // than a microsecond at the lowest rate on half of the Lanes.
  localparam realtime LIMIT = 10us;
  localparam realtime LOOK  = 100ns;

  int            die;

  // Port at which this die's own requests enter, and the one at which the
  // requests of the other die leave
  virtual tl_if request_tl_vif;
  virtual tl_if memory_tl_vif;

  // Scoreboard for the requests of this die
  tl_scoreboard score;
  fdi_monitor   fdi [NUM_DIES];

  int unsigned   too_long;

  local realtime     since       [flow_wait_e];
  local bit          is_reported [flow_wait_e];
  local realtime     longest;
  local int unsigned done;

  `uvm_component_utils(traffic_flow_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      #(LOOK);
      watch(FlowWaitRequest, request_tl_vif.a_valid === 1'b1 && request_tl_vif.a_ready !== 1'b1);
      watch(FlowWaitAnswer,  memory_tl_vif.d_valid === 1'b1 && memory_tl_vif.d_ready !== 1'b1);
      watch(FlowWaitRemoteDie, score.outstanding() > 0 && score.moves() == done);
      done = score.moves();
    end
  endtask

  // Only a wait during which both dies stay in Active counts
  local function void watch(flow_wait_e wait_kind, bit waits);
    realtime elapsed;
    foreach (fdi[i]) waits &= fdi[i].status == FdiStateActive;
    if (!waits || !since.exists(wait_kind)) begin
      since[wait_kind]       = $realtime;
      is_reported[wait_kind] = 0;
      return;
    end
    elapsed = $realtime - since[wait_kind];
    if (elapsed > longest) longest = elapsed;
    if (elapsed <= LIMIT || is_reported[wait_kind]) return;
    is_reported[wait_kind] = 1;
    too_long++;
    case (wait_kind)
      FlowWaitRequest: `uvm_error("request_taken_in_time", $sformatf(
        "expected %s to take a request within %0.0f us on a link that is up",
        ucie_env_cfg::die_name(die), LIMIT / 1us))
      FlowWaitAnswer: `uvm_error("answer_taken_in_time", $sformatf(
        "expected %s to take an answer within %0.0f us on a link that is up",
        ucie_env_cfg::die_name(die), LIMIT / 1us))
      default: `uvm_error("word_missing", $sformatf(
        {"expected one of %0d words from or to %s within %0.0f us on a link ",
         "that is up, none arrived"}, score.outstanding(),
        ucie_env_cfg::die_name(die), LIMIT / 1us))
    endcase
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("traffic_flow", $sformatf(
      "the longest wait of a word on a link that is up was %0.1f us",
      longest / 1us), UVM_LOW)
  endfunction
endclass
