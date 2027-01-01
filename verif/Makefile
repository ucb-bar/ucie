# Commands of the verification. README.md describes them.

TB         ?=
CONFIG     ?=
TEST       ?=
SKIP       ?=
SEED       ?=
SEEDS      ?=
FIRST_SEED ?=
FAULT      ?=
FAULT_SEEDS ?=
SIM        ?=
VERBOSITY  ?=
VARIANT    ?=
ARGS       ?=
TARGET     ?=
CHECK      ?=
JOBS       ?=
ALL        ?=
DRY_RUN    ?=
REOPEN     ?=

export TB CONFIG TEST SKIP SEED SEEDS FIRST_SEED FAULT FAULT_SEEDS SIM
export VERBOSITY VARIANT ARGS TARGET CHECK JOBS ALL DRY_RUN REOPEN

COMMANDS := list test waves formal debug coverage rtl cdc rdc requirements \
            regress status clean check-tools

.PHONY: help $(COMMANDS)

help:
	@python3 -B run.py help

$(COMMANDS):
	@python3 -B run.py $@
