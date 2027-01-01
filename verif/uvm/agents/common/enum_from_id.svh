// Finds the enum value that a message ID or a plusarg names, as snake_case
// turns the value's name into it
class enum_from_id #(type enum_t = no_rule_e);
  // Returns 0 if no value has this ID. The value is then the first of its type
  static function bit find(string id, output enum_t value);
    enum_t candidate = candidate.first();
    value = candidate;
    repeat (candidate.num()) begin
      if (snake_case(candidate.name()) == id) begin
        value = candidate;
        return 1;
      end
      candidate = candidate.next();
    end
    return 0;
  endfunction
endclass
