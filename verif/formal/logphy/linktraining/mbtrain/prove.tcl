# Deep covers need most of the time, so cap each pass. 10 minutes left no
# headroom on a loaded machine.
set_prove_time_limit 40m
prove -all
