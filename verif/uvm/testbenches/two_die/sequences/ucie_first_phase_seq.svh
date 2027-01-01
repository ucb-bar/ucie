// First training of a link with a gated clock, at the lowest rate, which
// only measures the clock phase. A failed try isn't an error yet, as software
// can start again with another phase.
class ucie_first_phase_seq extends ucie_basic_trainer_seq;
  // Progress of a try, in ascending order
  typedef enum int {
    SearchOutcomeNeverSwept,
    SearchOutcomeNothingPassed,
    SearchOutcomeNoEdge,
    SearchOutcomeNoLink,
    SearchOutcomeFound
  } search_outcome_e;

  search_outcome_e outcome = SearchOutcomeNeverSwept;

  // Far longer than an active link needs to show its status
  localparam realtime STATUS_DELAY = 5us;

  local bit      started;
  local realtime last_busy;

  `uvm_object_utils(ucie_first_phase_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    super.body();
    if (outcome == SearchOutcomeNoLink && log.link_up) outcome = SearchOutcomeFound;
  endtask

  virtual task train(ltsm_state_e state);
    if (state == LtsmStateDataTrainCenter1) outcome = SearchOutcomeNothingPassed;
    super.train(state);
    if (eye_known) outcome = SearchOutcomeNoLink;
  endtask

  // Start bit clears itself once training ends, with a link or an error.
  // The status of a link that comes up changes slightly later, as the layers
  // above have to follow. It is therefore only an error if the status doesn't
  // change for some time.
  protected virtual function bit gives_up(uvm_reg_data_t link);
    if (field_of(link, LINK_CTRL, "start_link_training") ||
        field_of(link, LINK_CTRL, "link_training")) begin
      started   = 1;
      last_busy = $realtime;
    end
    return started && $realtime > last_busy + STATUS_DELAY;
  endfunction

  // Sweep takes far longer than the steps before it, which either pass
  // immediately or hang until a timeout
  protected virtual function realtime time_limit();
    return outcome == SearchOutcomeNeverSwept ? cfg.first_try_limit : cfg.train_limit;
  endfunction

  protected virtual function void fail(string id, string message);
    if (id == "eye_without_edge") outcome = SearchOutcomeNoEdge;
    `uvm_info(id, {"no error yet, ", message}, UVM_LOW)
  endfunction
endclass
