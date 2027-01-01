# The LTSM resets both sides each time it passes RESET, so a reset can interrupt
# a handshake at any point, and the next handshake must start from the initial
# state
free_reset
