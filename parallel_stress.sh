#!/usr/bin/env bash
# Parallel stress test runner for ollamascope
# Tests how ollama handles concurrent requests
set -euo pipefail

# Load .env if exists
if [ -f .env ]; then
  set -a
  source .env
  set +a
fi

MODEL="${1:-${DEFAULT_MODEL:-gpt-oss:20b}}"
PARALLEL="${2:-2}"  # Number of concurrent runs
ROUNDS="${3:-1}"    # Number of rounds

echo "===== PARALLEL STRESS TEST ====="
echo "Model: $MODEL"
echo "Parallel: $PARALLEL concurrent requests"
echo "Rounds: $ROUNDS"
echo "Prompts: $(ls prompts/*.txt 2>/dev/null | wc -l) files"
echo

# Function to run a single test
run_test() {
  local prompt_file="$1"
  local round="$2"
  local worker_id="$3"
  
  name=$(basename "$prompt_file" .txt)
  tag="parallel_r${round}_w${worker_id}_${name}"
  
  echo "[Worker $worker_id] Starting: $name (round $round)"
  
  # Run and capture timing (suppress stdout but keep stderr for debugging)
  start_time=$(date +%s%3N)
  ./ollamascope.sh --model "$MODEL" --prompt-file "$prompt_file" --tag "$tag" >/dev/null
  end_time=$(date +%s%3N)
  duration_ms=$((end_time - start_time))
  
  echo "[Worker $worker_id] Completed: $name in ${duration_ms}ms"
}

export -f run_test  # Export function for parallel execution

for round in $(seq 1 "$ROUNDS"); do
  echo
  echo "--- Round $round of $ROUNDS ---"
  
  # Get all prompt files
  prompt_files=(prompts/*.txt)
  
  # Calculate how to distribute prompts across workers
  total_prompts=${#prompt_files[@]}
  
  echo "Launching $PARALLEL parallel workers for $total_prompts prompts..."
  echo
  
  # Use xargs for parallel execution with proper worker IDs
  # Create a sequence of worker IDs for each prompt
  worker_id=1
  for prompt_file in "${prompt_files[@]}"; do
    echo "$prompt_file $round $worker_id"
    worker_id=$(( (worker_id % PARALLEL) + 1 ))
  done | xargs -P "$PARALLEL" -n 3 bash -c 'run_test "$@"' _
  
  echo
  echo "Round $round complete"
done

echo
echo "===== PARALLEL TEST COMPLETE ====="
echo

# Analysis of parallel runs
echo "Performance comparison:"
echo "-----------------------"

# Find the latest parallel runs
latest_parallel=$(ls -dt runs/*parallel* 2>/dev/null | head -10)

if [ -n "$latest_parallel" ] && command -v jq >/dev/null 2>&1; then
  echo "Latest parallel runs (tok/s):"
  for dir in $latest_parallel; do
    if [ -f "$dir/summary.json" ]; then
      eval_rate=$(jq -r '.eval_rate_tps // 0' "$dir/summary.json")
      total_s=$(jq -r '.total_duration_s // 0' "$dir/summary.json")
      tag=$(basename "$dir" | grep -oP 'w\d+_\K[^_]+' || echo "unknown")
      worker=$(basename "$dir" | grep -oP 'w\K\d+' || echo "?")
      printf "  Worker %s - %-15s: %6.1f tok/s, %5.1fs\n" \
        "$worker" "$tag" "$eval_rate" "$total_s"
    fi
  done
  
  echo
  echo "Average rates by worker count:"
  
  # Group by parallelism level
  for p in 1 2 3 4; do
    avg=$(ls -d runs/*parallel_*_w${p}_* 2>/dev/null | \
      while read -r dir; do
        [ -f "$dir/summary.json" ] && jq -r '.eval_rate_tps // 0' "$dir/summary.json"
      done | awk '{sum+=$1; n++} END {if(n>0) print sum/n; else print 0}')
    
    if [ "${avg%.*}" -gt 0 ] 2>/dev/null; then
      printf "  %d workers: %.1f tok/s avg\n" "$p" "$avg"
    fi
  done
else
  echo "Results in: runs/*parallel*"
  echo "(Install jq for detailed analysis)"
fi