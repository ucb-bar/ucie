// Compares every request and every answer over the link, with one instance per
// direction. A word that is lost, changed or out of order is an error.
`uvm_analysis_imp_decl(_sent)
`uvm_analysis_imp_decl(_arrived)
`uvm_analysis_imp_decl(_answered)
`uvm_analysis_imp_decl(_returned)

class tl_scoreboard extends uvm_scoreboard;
  uvm_analysis_imp_sent     #(tl_seq_item, tl_scoreboard) sent_export;
  uvm_analysis_imp_arrived  #(tl_seq_item, tl_scoreboard) arrived_export;
  uvm_analysis_imp_answered #(tl_seq_item, tl_scoreboard) answered_export;
  uvm_analysis_imp_returned #(tl_seq_item, tl_scoreboard) returned_export;

  int unsigned words_checked;
  int unsigned answers_checked;

  local tl_seq_item requests [$];
  local tl_seq_item answers  [$];

  // Set by a test that ends the link with words in flight. Some may be lost
  // then, but the later ones still have to be correct and in order.
  local bit          may_lose;
  local int unsigned lost;

  // Expected contents of the far memory, by byte
  local logic [7:0] model [logic [TL_ADDR_W-1:0]];

  `uvm_component_utils(tl_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_export     = new("sent_export", this);
    arrived_export  = new("arrived_export", this);
    answered_export = new("answered_export", this);
    returned_export = new("returned_export", this);
  endfunction

  function void write_sent(tl_seq_item item);
    requests.push_back(item);
  endfunction

  function void write_arrived(tl_seq_item item);
    tl_seq_item want;
    if (requests.size() == 0) begin
      `uvm_error("sb_extra_request", $sformatf("%s arrived but was never sent",
                                       item.convert2string()))
      return;
    end
    if (may_lose) begin
      int found [$] = requests.find_first_index(r) with (same_request(r, item));
      if (found.size() > 0) repeat (found[0]) begin
        void'(requests.pop_front());
        lost++;
      end
    end
    want = requests.pop_front();
    if (!same_request(want, item))
      `uvm_error("sb_request", $sformatf("expected %s, actual %s",
        want.convert2string(), item.convert2string()))
    words_checked++;
  endfunction

  function void write_answered(tl_seq_item item);
    answers.push_back(item);
  endfunction

  function void write_returned(tl_seq_item item);
    tl_seq_item want;
    if (answers.size() == 0) begin
      `uvm_error("sb_extra_answer", $sformatf("answer to %s has no request",
                                       item.convert2string()))
      return;
    end
    if (may_lose) begin
      int found [$] = answers.find_first_index(a) with (
        a.address === item.address && a.opcode === item.opcode);
      if (found.size() > 0) repeat (found[0]) begin
        forget_bytes(answers.pop_front());
        lost++;
      end
    end
    want = answers.pop_front();
    if (want.address !== item.address || want.opcode !== item.opcode)
      `uvm_error("sb_answer", $sformatf("expected the answer to %s, actual %s",
        want.convert2string(), item.convert2string()))
    if (item.denied !== 1'b0 || item.corrupt !== 1'b0)
      `uvm_error("sb_denied", $sformatf("denied %b corrupt %b on %s",
        item.denied, item.corrupt, item.convert2string()))
    check_against_model(item);
    answers_checked++;
  endfunction

  local function bit same_request(tl_seq_item a, tl_seq_item b);
    if (a.opcode !== b.opcode || a.address !== b.address ||
        a.size !== b.size || a.mask !== b.mask) return 0;
    if (!a.is_write()) return 1;
    foreach (a.mask[i])
      if (a.mask[i] && a.data[i*8 +: 8] !== b.data[i*8 +: 8]) return 0;
    return 1;
  endfunction

  local function void check_against_model(tl_seq_item item);
    logic [TL_ADDR_W-1:0] base = item.address & ~(TL_MASK_W - 1);
    foreach (item.mask[i]) begin
      if (!item.mask[i]) continue;
      if (item.is_write()) model[base + i] = item.data[i*8 +: 8];
      else if (model.exists(base + i) &&
               model[base + i] !== item.rsp_data[i*8 +: 8])
        `uvm_error("sb_read", $sformatf(
          "read 0x%0h at 0x%0h, the model holds 0x%0h", item.rsp_data[i*8 +: 8],
          base + i, model[base + i]))
    end
  endfunction

  function int unsigned outstanding();
    return requests.size() + answers.size();
  endfunction

  // Write whose answer was lost may have been executed, so the values of its
  // bytes are unknown
  local function void forget_bytes(tl_seq_item item);
    logic [TL_ADDR_W-1:0] base = item.address & ~(TL_MASK_W - 1);
    if (!item.is_write()) return;
    foreach (item.mask[b]) if (item.mask[b]) model.delete(base + b);
  endfunction

  function void allow_loss();
    may_lose = 1;
    lost     = 0;
  endfunction

  function bit may_be_lost();
    return may_lose;
  endfunction

  // Called once all traffic has stopped. Returns the number of requests without
  // an answer. They were lost with the link, unless the link lost no word. In
  // that case an engine without credits still holds them.
  function int unsigned end_loss(bit words_lost);
    if (words_lost) begin
      lost += requests.size() + answers.size();
      foreach (answers[i]) forget_bytes(answers[i]);
      requests.delete();
      answers.delete();
    end
    may_lose = 0;
    return lost;
  endfunction

  // Returns a count that changes with every observed word
  function int unsigned moves();
    return requests.size() + answers.size() + 2 * words_checked +
           2 * answers_checked;
  endfunction

  function void check_phase(uvm_phase phase);
    if (requests.size() > 0)
      `uvm_error("sb_lost_request", $sformatf(
        "%0d requests never arrived, the first is %s", requests.size(),
        requests[0].convert2string()))
    if (answers.size() > 0)
      `uvm_error("sb_lost_answer", $sformatf(
        "%0d answers are missing, the first is to %s", answers.size(),
        answers[0].convert2string()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("tilelink_words_checked", $sformatf(
      "%0d requests and %0d answers checked", words_checked,
      answers_checked), UVM_LOW)
  endfunction
endclass
