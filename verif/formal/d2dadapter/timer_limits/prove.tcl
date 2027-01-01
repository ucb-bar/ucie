# No reset sequence, so every register starts with any value. Each rule covers
# one clock, so it holds from every state.
reset -none
prove -all -time_limit 10m
