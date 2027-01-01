// States in which the design received a word while one of its Receivers was
// disabled or not ready yet, so that the word may contain undefined samples
class receiver_noise_coverage extends uvm_subscriber #(noisy_receivers_s);
  remote_link_status status;

  `uvm_component_utils(receiver_noise_coverage)

  covergroup noise with function sample(training_state_e now,
                                        noisy_receivers_s receivers_with_noise);
    option.per_instance = 1;
    option.comment = "LTSM-12, noise on Lanes that are off";
    state: coverpoint now {
      bins state[] = {[StateMbInitRepairVal:StatePhyRetrain]};

      // No clock runs in these states, because a free-running clock restarts
      // only in RXCLKCAL. No word can arrive without a clock, which
      // `no_word_without_clock_edge` checks for the remote's model
      ignore_bins without_clock = {StateMbTrainSpeedIdle, StateMbTrainTxSelfCal,
                                   StateMbTrainRepair};
    }
    data: coverpoint receivers_with_noise.data;
    valid: coverpoint receivers_with_noise.valid;
    track: coverpoint receivers_with_noise.track;
    data_by_state: cross state, data;
    valid_by_state: cross state, valid;
    track_by_state: cross state, track;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    noise = new();
  endfunction

  virtual function void write(noisy_receivers_s t);
    noise.sample(status.state, t);
    if (status.state inside {StateMbTrainSpeedIdle, StateMbTrainTxSelfCal,
                             StateMbTrainRepair})
      `uvm_error("no_word_without_clock_edge", $sformatf(
          "expected no word from the remote in %s, actual one",
          status.state.name()))
  endfunction
endclass
