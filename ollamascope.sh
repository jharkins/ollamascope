#!/usr/bin/env bash
# ollamascope — "trigger + capture" wrapper for ollama runs
# Captures: ollama --verbose output, GPU CSV (nvidia-smi), CPU/RAM CSV (dstat), and a summary JSON.
# Dependencies: bash, ollama, grep/sed/awk, date, dstat, nvidia-smi (optional), jq (optional)
set -euo pipefail

# ---------- load .env if exists ----------
if [ -f .env ]; then
  set -a  # export all vars
  source .env
  set +a
fi

# ---------- defaults ----------
MODEL=""
PROMPT=""
PROMPT_FILE=""
INTERVAL="${DEFAULT_INTERVAL:-1}"
OUTDIR="${DEFAULT_OUTDIR:-runs}"
TAG=""
CAPTURE_GPU="1"

# ---------- helpers ----------
die() { echo "error: $*" >&2; exit 1; }

need() {
  command -v "$1" >/dev/null 2>&1 || die "missing dependency: $1"
}

iso_utc() { date -u +"%Y-%m-%dT%H-%M-%SZ"; }
ms_now()   { date +%s%3N; }

# Parse ollama footer metrics safely
parse_footer() {
  local logfile="$1"
  
  # First strip ANSI escape codes from the log
  local clean_log=$(mktemp)
  sed 's/\x1B\[[0-9;?]*[a-zA-Z]//g' "$logfile" > "$clean_log"

  # Strip trailing 's' where needed, tolerate spacing
  local total_s load_s eval_s eval_rate prompt_eval_rate eval_count prompt_eval_count

  total_s=$(awk '/^total duration:/ {gsub(/s/,"",$3); print $3}' "$clean_log" | tail -n1)
  load_s=$(awk '/^load duration:/ {gsub(/s/,"",$3); print $3}' "$clean_log" | tail -n1)
  eval_s=$(awk '/^eval duration:/ {gsub(/s/,"",$3); print $3}' "$clean_log" | tail -n1)

  eval_rate=$(awk '/^eval rate:/ {print $(NF-1)}' "$clean_log" | tail -n1)
  prompt_eval_rate=$(awk '/^prompt eval rate:/ {print $(NF-1)}' "$clean_log" | tail -n1)

  eval_count=$(awk '/^eval count:/ {print $(NF-1)}' "$clean_log" | tail -n1)
  prompt_eval_count=$(awk '/^prompt eval count:/ {print $(NF-1)}' "$clean_log" | tail -n1)
  
  rm "$clean_log"

  echo "$total_s|$load_s|$eval_s|$eval_rate|$prompt_eval_rate|$eval_count|$prompt_eval_count"
}

# ---------- args ----------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --model) MODEL="${2:-}"; shift 2;;
    --prompt) PROMPT="${2:-}"; shift 2;;
    --prompt-file) PROMPT_FILE="${2:-}"; shift 2;;
    --interval) INTERVAL="${2:-1}"; shift 2;;
    --outdir) OUTDIR="${2:-runs}"; shift 2;;
    --tag) TAG="${2:-}"; shift 2;;
    --no-gpu) CAPTURE_GPU="0"; shift 1;;
    -h|--help)
      cat <<EOF
Usage: $0 --model <name[:tag]> [--prompt "<text>" | --prompt-file path]
          [--interval 1] [--tag mylabel] [--outdir runs] [--no-gpu]

Examples:
  $0 --model gpt-oss:20b --prompt "Explain recursion"
  $0 --model llama3.1:8b --prompt-file prompts/factorial.md --tag warm
EOF
      exit 0;;
    *)
      die "unknown arg: $1"
  esac
done

if [[ -z "$MODEL" ]]; then
  if [[ -n "${DEFAULT_MODEL:-}" ]]; then
    MODEL="$DEFAULT_MODEL"
  else
    cat >&2 <<EOF
Error: --model is required

Try this example:
  $0 --model gpt-oss:20b --prompt "Explain the Fermi paradox in one paragraph"

Or see all options:
  $0 --help
EOF
    exit 1
  fi
fi
if [[ -z "$PROMPT" && -z "$PROMPT_FILE" ]]; then
  cat >&2 <<EOF
Error: --prompt or --prompt-file is required

Try this example:
  $0 --model gpt-oss:20b --prompt "Explain the Fermi paradox in one paragraph"

Or see all options:
  $0 --help
EOF
  exit 1
fi
if [[ -n "$PROMPT" && -n "$PROMPT_FILE" ]]; then
  die "use only one of --prompt or --prompt-file"
fi

# ---------- checks ----------
need ollama
need dstat
[[ "$CAPTURE_GPU" == "1" ]] && command -v nvidia-smi >/dev/null 2>&1 || CAPTURE_GPU="0"
HOSTNAME_SHORT="$(hostname -s || echo host)"
RUN_ID="$(iso_utc)_${HOSTNAME_SHORT}_$(echo "$MODEL" | tr ':' '-' | tr '/' '-')"
[[ -n "$TAG" ]] && RUN_ID="${RUN_ID}_${TAG}"
RUN_DIR="${OUTDIR}/${RUN_ID}"
mkdir -p "$RUN_DIR"

# ---------- materialize prompt ----------
if [[ -n "$PROMPT_FILE" ]]; then
  cp "$PROMPT_FILE" "${RUN_DIR}/prompt.txt"
else
  printf "%s\n" "$PROMPT" > "${RUN_DIR}/prompt.txt"
fi

# ---------- meta snapshot ----------
{
  echo "run_id: ${RUN_ID}"
  echo "model: ${MODEL}"
  echo "host: ${HOSTNAME_SHORT}"
  echo "interval_s: ${INTERVAL}"
  echo "start_iso_utc: $(iso_utc)"
  echo "ollama list:"
  ollama list || true
  echo
  echo "uname -a:"
  uname -a || true
  echo
  echo "GPU inventory:"
  command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L || echo "nvidia-smi not available"
} > "${RUN_DIR}/meta.txt"

# ---------- start samplers ----------
GPU_PID=""
SYS_PID=""

if [[ "$CAPTURE_GPU" == "1" ]]; then
  nvidia-smi --query-gpu=timestamp,index,utilization.gpu,utilization.memory,memory.used,memory.total,temperature.gpu,power.draw \
             --format=csv -l "$INTERVAL" > "${RUN_DIR}/gpu_metrics.csv" &
  GPU_PID=$!
fi

dstat --time --cpu --mem --load --output "${RUN_DIR}/sys_metrics.csv" "$INTERVAL" >/dev/null 2>&1 &
SYS_PID=$!

cleanup() {
  [[ -n "$GPU_PID" ]] && kill "$GPU_PID" 2>/dev/null || true
  [[ -n "$SYS_PID"  ]] && kill "$SYS_PID"  2>/dev/null || true
}
trap cleanup EXIT

# ---------- run ollama ----------
START_MS="$(ms_now)"
if [[ -n "$PROMPT_FILE" ]]; then
  # read prompt file into a single argument safely
  PROMPT_CONTENT=$(cat "${RUN_DIR}/prompt.txt")
  ollama run "$MODEL" --verbose "$PROMPT_CONTENT" 2>&1 | tee "${RUN_DIR}/run.log"
else
  ollama run "$MODEL" --verbose "$PROMPT" 2>&1 | tee "${RUN_DIR}/run.log"
fi
END_MS="$(ms_now)"

# ---------- stop samplers ----------
cleanup
trap - EXIT

# ---------- parse footer & write summary ----------
FOOTER="$(parse_footer "${RUN_DIR}/run.log")"
TOTAL_S=$(echo "$FOOTER" | cut -d'|' -f1)
LOAD_S=$(echo "$FOOTER" | cut -d'|' -f2)
EVAL_S=$(echo "$FOOTER" | cut -d'|' -f3)
EVAL_RATE=$(echo "$FOOTER" | cut -d'|' -f4)
PROMPT_RATE=$(echo "$FOOTER" | cut -d'|' -f5)
EVAL_COUNT=$(echo "$FOOTER" | cut -d'|' -f6)
PROMPT_COUNT=$(echo "$FOOTER" | cut -d'|' -f7)

# Prefer jq if present; otherwise write minimal JSON manually
if command -v jq >/dev/null 2>&1; then
  # Ensure all values are numbers, default to 0 if empty
  TOTAL_S="${TOTAL_S:-0}"
  LOAD_S="${LOAD_S:-0}"
  EVAL_S="${EVAL_S:-0}"
  EVAL_RATE="${EVAL_RATE:-0}"
  PROMPT_RATE="${PROMPT_RATE:-0}"
  EVAL_COUNT="${EVAL_COUNT:-0}"
  PROMPT_COUNT="${PROMPT_COUNT:-0}"
  
  # Validate numbers (set to 0 if not a valid number)
  [[ "$TOTAL_S" =~ ^[0-9.]+$ ]] || TOTAL_S="0"
  [[ "$LOAD_S" =~ ^[0-9.]+$ ]] || LOAD_S="0"
  [[ "$EVAL_S" =~ ^[0-9.]+$ ]] || EVAL_S="0"
  [[ "$EVAL_RATE" =~ ^[0-9.]+$ ]] || EVAL_RATE="0"
  [[ "$PROMPT_RATE" =~ ^[0-9.]+$ ]] || PROMPT_RATE="0"
  [[ "$EVAL_COUNT" =~ ^[0-9]+$ ]] || EVAL_COUNT="0"
  [[ "$PROMPT_COUNT" =~ ^[0-9]+$ ]] || PROMPT_COUNT="0"
  
  jq -n \
    --arg run_id "$RUN_ID" \
    --arg model "$MODEL" \
    --arg hostname "$HOSTNAME_SHORT" \
    --argjson start_ms "$START_MS" \
    --argjson end_ms "$END_MS" \
    --argjson total_s "$TOTAL_S" \
    --argjson load_s "$LOAD_S" \
    --argjson eval_s "$EVAL_S" \
    --argjson eval_rate "$EVAL_RATE" \
    --argjson prompt_eval_rate "$PROMPT_RATE" \
    --argjson eval_count "$EVAL_COUNT" \
    --argjson prompt_eval_count "$PROMPT_COUNT" \
    '{
      run_id: $run_id,
      model: $model,
      hostname: $hostname,
      start_ts_ms: $start_ms,
      end_ts_ms: $end_ms,
      total_duration_s: $total_s,
      load_duration_s: $load_s,
      eval_duration_s: $eval_s,
      eval_rate_tps: $eval_rate,
      prompt_eval_rate_tps: $prompt_eval_rate,
      eval_count: $eval_count,
      prompt_eval_count: $prompt_eval_count
    }' > "${RUN_DIR}/summary.json" 2>/dev/null || {
    # Fallback if jq still fails
    cat > "${RUN_DIR}/summary.json" <<EOF
{
  "run_id": "${RUN_ID}",
  "model": "${MODEL}",
  "hostname": "${HOSTNAME_SHORT}",
  "start_ts_ms": ${START_MS},
  "end_ts_ms": ${END_MS},
  "total_duration_s": ${TOTAL_S:-0},
  "load_duration_s": ${LOAD_S:-0},
  "eval_duration_s": ${EVAL_S:-0},
  "eval_rate_tps": ${EVAL_RATE:-0},
  "prompt_eval_rate_tps": ${PROMPT_RATE:-0},
  "eval_count": ${EVAL_COUNT:-0},
  "prompt_eval_count": ${PROMPT_COUNT:-0}
}
EOF
  }
else
  cat > "${RUN_DIR}/summary.json" <<EOF
{
  "run_id": "${RUN_ID}",
  "model": "${MODEL}",
  "hostname": "${HOSTNAME_SHORT}",
  "start_ts_ms": ${START_MS},
  "end_ts_ms": ${END_MS},
  "total_duration_s": ${TOTAL_S:-0},
  "load_duration_s": ${LOAD_S:-0},
  "eval_duration_s": ${EVAL_S:-0},
  "eval_rate_tps": ${EVAL_RATE:-0},
  "prompt_eval_rate_tps": ${PROMPT_RATE:-0},
  "eval_count": ${EVAL_COUNT:-0},
  "prompt_eval_count": ${PROMPT_COUNT:-0}
}
EOF
fi

echo
echo "ollamascope: captured run → ${RUN_DIR}"
echo "  - run.log (ollama output)"
echo "  - gpu_metrics.csv"
echo "  - sys_metrics.csv"
echo "  - prompt.txt, meta.txt, summary.json"