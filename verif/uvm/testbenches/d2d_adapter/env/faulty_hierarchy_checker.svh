// Checker of the order of the two interfaces with a planted fault. It receives
// a word on RDI after the end of the link, a wrong step out of LinkError, or an
// exit that took too long
class faulty_hierarchy_checker extends link_hierarchy_checker;
  int unsigned moments;
  local access_fault_e fault;

  // RDI has entered LinkError again as FDI left it
  local bit has_crossed;

  `uvm_component_utils(faulty_hierarchy_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(access_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no fault chosen")
  endfunction

  // With LinkError on RDI, or in the Reset after it
  local function bit is_wrong_time();
    if (fault == AccessFaultOffersWordInLinkError)
      return link.rdi == StatusLinkError && !is_active(link.fdi) &&
             !rdi_link.may_show_words;
    return fault == AccessFaultOffersOldWord && link.rdi == StatusReset;
  endfunction

  virtual function void note_rdi_event(layer_event item);
    layer_event offered;
    super.note_rdi_event(item);
    if (!(item.kind inside {LayerEventTrainingChanged, LayerEventRequestChanged}) ||
        !is_wrong_time() || item.now.pl_stallreq ||
        $realtime - link.went_down_at <= cfg.crossing_time()) return;
    offered = layer_event::type_id::create("offered");
    offered.kind = LayerEventWordOffered;
    offered.past = item.past;
    offered.now = item.now;
    offered.now.lp_valid = 1;
    super.note_rdi_event(offered);
    moments++;
  endfunction

  // As if FDI had left one clock after the last permitted one
  protected virtual function void judge_agreed_exit();
    if (agreed_exit.is_running &&
        fault == AccessFaultLingersAfterAgreedExit) begin
      agreed_exit.clocks = agreed_exit.limit() + 1;
      moments++;
    end
    super.judge_agreed_exit();
  endfunction

  protected virtual function void judge_remote_exit();
    if (fault == AccessFaultLingersAfterRequest) begin
      remote_exit.clocks = remote_exit.limit() + 1;
      moments++;
    end
    super.judge_remote_exit();
  endfunction

  protected virtual function void judge_exit_wait();
    if (fault == AccessFaultOutlastsExitWait) begin
      exit_waited = longest_exit_wait() + cfg.clock_period;
      moments++;
    end
    super.judge_exit_wait();
  endfunction

  protected virtual function void judge_linkerror_left(bit rdi_has_left);
    if (fault == AccessFaultLeavesLinkErrorAlone) begin
      rdi_has_left = 0;
      moments++;
    end
    super.judge_linkerror_left(rdi_has_left);
  endfunction

  protected virtual function void judge_linkerror_exit();
    if (fault == AccessFaultLeavesLinkErrorUnrequested) begin
      exit_is_asked = 0;
      moments++;
    end
    super.judge_linkerror_exit();
  endfunction

  protected virtual function void judge_request_ahead();
    if (fault == AccessFaultRequestsAheadOfFdi) begin
      clocks_ahead_of_fdi = cfg.get_linkerror_limit() + 1;
      moments++;
    end
    super.judge_request_ahead();
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (from == StatusLinkError)
      has_crossed = link.rdi == StatusLinkError &&
                    link.rdi_since == $realtime;
    if (fault == AccessFaultForgetsMissedExit && link.shows_missed_exit) moments++;
    else if (fault == AccessFaultForgetsCrossedFailure && has_crossed &&
             link.fdi == StatusLinkError) moments++;
    else super.note_fdi_change(from, item);
  endfunction

  protected virtual function void judge_answered_exit();
    if (fault == AccessFaultLingersAfterAnswer) begin
      answered_exit.clocks = answered_exit.limit() + 1;
      moments++;
    end
    super.judge_answered_exit();
  endfunction
endclass
