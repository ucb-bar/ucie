// Rule counting, random delays and expected errors for all agents
package agent_common_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "agent_macros.svh"

  parameter int unsigned BITS_PER_BYTE = 8;
  parameter int unsigned PERCENT = 100;

  function automatic bit happens(int unsigned percent);
    return $urandom_range(PERCENT - 1) < percent;
  endfunction

  function automatic bit is_upper_case(byte character);
    return character >= "A" && character <= "Z";
  endfunction

  function automatic bit is_lower_case(byte character);
    return character >= "a" && character <= "z";
  endfunction

  // Turns UpperCamelCase into the form of message IDs and plusargs. A digit
  // starts no word, so StateRequestL1 becomes state_request_l1
  function automatic string snake_case(string name);
    snake_case = "";
    for (int i = 0; i < name.len(); i++) begin
      bit follows_word = i > 0 && !is_upper_case(name[i - 1]) &&
                         name[i - 1] != "_";
      bit starts_word = i > 0 && i + 1 < name.len() &&
                        is_upper_case(name[i - 1]) &&
                        is_lower_case(name[i + 1]);
      if (is_upper_case(name[i]) && (follows_word || starts_word))
        snake_case = {snake_case, "_"};
      snake_case = {snake_case, name.substr(i, i)};
    end
    return snake_case.tolower();
  endfunction

  `include "random_delay.svh"
  `include "crossing_round.svh"
  `include "rule_judge.svh"
  `include "protocol_rule_checker.svh"
  `include "enum_from_id.svh"
  `include "judge_watch.svh"
  `include "expected_error_catcher.svh"
endpackage
