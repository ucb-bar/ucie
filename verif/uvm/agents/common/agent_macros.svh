`ifndef AGENT_MACROS_SVH
`define AGENT_MACROS_SVH

// Checks one rule. MESSAGE is a $sformatf argument list in parentheses.
// Checkers run on every clock, so the message is only formatted when the rule
// fails.
`define AGENT_CHECK_RULE(RULE, HOLDS, MESSAGE) \
  begin \
    if (!evaluate(RULE, HOLDS)) report_violation(RULE, $sformatf MESSAGE); \
  end

`endif
