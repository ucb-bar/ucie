# The count helpers need the word helpers as lemmas, and the verdicts need the
# count helpers, so prove them in that order
set p {.*u_checker\.}
prove -property \
  "${p}(assert_pr_inv_control|assert_pr_inv_pipe|.*assert_pr_inv_word)" \
  -regexp -engine_mode {M N Hp}
prove -property "${p}.*assert_pr_inv_(count|run)" -regexp -with_proven \
  -engine_mode {M N Hp}
prove -all -with_proven
