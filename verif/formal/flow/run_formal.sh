#!/bin/bash
# Runs Jasper on one formal target. It doesn't need Mill and works on any
# directory with rtl/filelist.f, verif_cfg_pkg.sv and target.tcl.
#
#   run_formal.sh <target> <elab dir> <work dir>
#                 [--gui|--cov|--reach|--xprop|--copies|--lint [module]|--conn]
#   run_formal.sh --inputs <target> <elab dir>
#
# The checker and interfaces come from the target's sva.f, under
# verif/formal/<layer>/. Exits nonzero on a counterexample, an unreached cover
# or a vacuous assert.
#
# Options:
#   --cov      also measures coverage into coverage.html
#   --reach    only measures what stimuli reach, in the narrower environment of
#              the target's cov_reach.tcl, for items too deep for the full one
#   --xprop    writes xprop_*.html and exits nonzero if an X can reach a checked
#              signal or a check remains open
#   --copies   shows on two copies of the design that no register or output
#              depends on a value that was never written, and exits nonzero if
#              this remains open
#   --lint     writes lint.html. With a module it lints only that module of the
#              target's RTL, for checks too deep to decide from the target's top
#   --conn     proves the target's conn.csv and exits nonzero on a broken path
#   --inputs   prints the checksums of all files that a run reads, and runs
#              nothing
#
# With DRY_RUN set it only prints the commands.
set -euo pipefail

flow_dir=$(cd "$(dirname "$0")" && pwd)
only_inputs=
if [[ $1 == --inputs ]]; then
  only_inputs=1
  shift
fi
target=$1
elab_dir=$(realpath -m "$2")
work_dir=${3:+$(realpath -m "$3")}
dry_run=${DRY_RUN:-}
mode=${4:-}

# With the settings of this build the target has nothing to check
if [[ -f $elab_dir/skipped.txt ]]; then
  echo "$target is skipped, $(cat "$elab_dir/skipped.txt")"
  exit 0
fi

: "${JG_JOBS:=8}"
if [[ -z $dry_run && ! -d $elab_dir ]]; then
  echo "$elab_dir does not exist" >&2
  exit 1
fi
if [[ -z $only_inputs$dry_run ]] && ! command -v jg > /dev/null; then
  echo "jg is not on PATH" >&2
  exit 1
fi
export VERIF_ROOT=$(cd "$flow_dir/../.." && pwd)
export VERIF_TARGET=$target VERIF_ELAB=$elab_dir
export JG_JOBS

# Files that this run read, to check later whether its results are still
# valid. Comments in the RTL hold source line numbers, so they are left out.
target_dir=$(dirname "$(find "$VERIF_ROOT/formal" -path "*/$target/sva.f")")
list_inputs() {
  # Target's folder, the flow, and the files that their scripts load, which
  # are single scripts or the folder of another target. These may load more, so
  # the search repeats until the list no longer changes.
  (cd "$VERIF_ROOT/formal"
   list=$(find "$target_dir" flow -maxdepth 1 -type f |
     sed "s|^$VERIF_ROOT/formal/||" | sort -u)
   while :; do
     scripts=$(cat /dev/null $(grep '\.tcl$' <<< "$list") | tr '\n\\' '  ')
     loads=$(sed 's/\.\. *\([a-z0-9_]*\)/\n<\1>\n/g' <<< "$scripts" |
       sed -n 's/^<\(..*\)>$/\1/p' | sort -u)
     more=$({ echo "$list"
       for loaded in $loads; do
         for found_dir in $(find . -type d -name "$loaded"); do
           find "$found_dir" -maxdepth 1 -type f | sed 's|^\./||'
         done
       done
       sed 's|root/formal/\([a-z0-9_/]*\.tcl\)|\n<\1>\n|g' <<< "$scripts" |
         sed -n 's/^<\(..*\)>$/\1/p'; } | sort -u)
     [[ $more == "$list" ]] && break
     list=$more
   done
   { grep -v '^ *\(//\|#\|$\)' "$target_dir/sva.f"; echo "$list"; } |
     sort -u | xargs md5sum | sed 's|  |  formal/|')
  for file_name in "$elab_dir"/rtl/*.*v "$elab_dir"/verif_cfg_pkg.sv "$elab_dir"/target.tcl; do
    echo "$(sed 's|//.*||' "$file_name" | md5sum | cut -d' ' -f1)  ${file_name#"$elab_dir"/}"
  done
}
if [[ -n $only_inputs ]]; then
  list_inputs
  exit 0
fi

if [[ -z $dry_run ]]; then
  mkdir -p "$work_dir"
  cd "$work_dir"
  list_inputs > inputs.txt
fi

# run_jasper <log, or empty for the terminal> <option>...
#
# Scripts read the VERIF_ variables, so a printed command names them all
run_jasper() {
  local log=$1 name settings=()
  shift
  if [[ -n $dry_run ]]; then
    for name in JG_JOBS "${!VERIF_@}"; do
      settings+=("$name=${!name}")
    done
    echo "cd $work_dir &&"\
      "$(printf '%q ' env "${settings[@]}" jg "$@")${log:+> $log 2>&1}"
  elif [[ -n $log ]]; then
    jg "$@" > "$log" 2>&1
  else
    jg "$@"
  fi
}

# Precondition covers are Jasper's vacuity check of each assert
judge() {
  awk '
    $3 == "elsewhere" { left[$4]++; next }
    { total++ }
    $2 == "assert" && $3 != "proven" { failed++; print "FAIL " $1 " " $3 }
    $2 == "cover" && $3 != "covered" && $3 != "skew_only" {
      failed++; print "FAIL " $1 " " $3
    }
    END {
      for (target in left) {
        printf "%d properties are left to %s\n", left[target], target
      }
      printf "%d properties, %d failing\n", total, failed
      exit failed > 0 || !total
    }
  ' status.txt
}

# Long target may split its proof into the parts named in parts.txt. Each part
# is a separate session with all jobs, in parallel with the others. A part lists
# the properties it leaves to another part, and together the parts have to hold
# every property once.
if [[ -z $mode && -z ${VERIF_PART:-} && -f $target_dir/parts.txt ]]; then
  mapfile -t parts < <(grep -v '^ *\(#\|$\)' "$target_dir/parts.txt")
  sessions=()
  for part in "${parts[@]}"; do
    if [[ -n $dry_run ]]; then
      VERIF_PART=$part "$flow_dir/run_formal.sh" "$target" "$elab_dir" \
        "$work_dir/$part"
      continue
    fi
    rm -f "$part/status.txt"
    VERIF_PART=$part "$flow_dir/run_formal.sh" "$target" "$elab_dir" "$part" \
      > "$part.txt" 2>&1 &
    sessions+=($!)
  done
  [[ -z $dry_run ]] || exit 0
  # Properties that a part leaves open are judged with the rest below
  for session in "${sessions[@]}"; do wait "$session" || true; done
  python3 "$flow_dir/join_parts.py" "${parts[@]}" > status.txt
  judge
  exit
fi

if [[ $mode == --gui ]]; then
  export VERIF_GUI=1
  run_jasper "" -tcl "$flow_dir/debug.tcl"
  exit
fi

# Coverage run waives the wires that conn.csv proves, so these are proven
# first, on the same RTL. A row that fails ends the run here.
if [[ $mode == --cov && -f $target_dir/conn.csv ]]; then
  "$flow_dir/run_formal.sh" "$target" "$elab_dir" "$work_dir/conn" --conn
fi

if [[ $mode == --copies ]]; then
  # Dry run may run before the Verilog is generated
  top='<top>'
  if [[ -z $dry_run || -f $elab_dir/target.tcl ]]; then
    top=$(sed -n 's/^set TOP //p' "$elab_dir/target.tcl")
  fi
  copies=(python3 "$flow_dir/two_copies.py" "$elab_dir/rtl/$top.sv"
    "$target_dir/two_copies_inputs.txt" TwoCopies.sv)
  if [[ -n $dry_run ]]; then
    echo "cd $work_dir && ${copies[*]}"
    run_jasper jg.log -fpv -batch -tcl "$flow_dir/two_copies.tcl"
    exit
  fi
  "${copies[@]}"
  rm -f copies.txt
  if ! run_jasper jg.log -fpv -batch -tcl "$flow_dir/two_copies.tcl" ||
      [[ ! -s copies.txt ]]; then
    tail -20 jg.log
    echo "jasper failed, see $work_dir/jg.log" >&2
    exit 1
  fi
  awk '
    { total++ }
    $1 != "proven" { failed++; print "FAIL " $0 }
    END {
      printf "%d statements, %d not proven\n", total, failed
      exit failed > 0 || !total
    }
  ' copies.txt
  exit
fi

# --cov, --xprop, --lint and --conn use the same setup with another Jasper app
case $mode in
  --cov) app=cov ;;
  --reach) app=cov; export VERIF_COV_REACH=1 ;;
  --xprop) app=xprop ;;
  --lint) app=superlint ;;
  --conn) app=conn ;;
  *) app=fpv ;;
esac
export VERIF_APP=${app/superlint/lint}
if [[ $app == superlint && -n ${5:-} ]]; then
  export VERIF_LINT_MODULE=$5
fi

if ! run_jasper jg.log "-$app" -batch -tcl "$flow_dir/formal.tcl"; then
  tail -20 jg.log
  echo "jasper failed, see $work_dir/jg.log" >&2
  exit 1
fi

[[ -z $dry_run ]] || exit 0

# These runs leave their reports for review or for cov_merge.py
if [[ $app == xprop || $app == superlint || $mode == --reach ]]; then
  ls "$PWD"/*.html
  [[ $app == xprop ]] || exit 0
  # Each kind of check ends with a summary in the log
  awk '
    /^X CHECKS START/ { started = 1; total = failed = 0 }
    $1 == "-" && $3 == ":" && $2 ~ /^(proven|cex|ar_cex|undetermined|unknown|error)$/ {
      total += $4
      if ($2 != "proven") failed += $4
    }
    END {
      printf "%d X checks, %d not proven\n", total, failed
      exit failed > 0 || !total || !started
    }
  ' jg.log
  exit
fi

judge
