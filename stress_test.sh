#!/usr/bin/env bash
# Stress test runner for ollamascope
set -euo pipefail

# Load .env if exists
if [ -f .env ]; then
  set -a
  source .env
  set +a
fi

MODEL="${1:-${DEFAULT_MODEL:-gpt-oss:20b}}"
ROUNDS="${2:-${DEFAULT_ROUNDS:-1}}"
DELAY="${STRESS_DELAY:-0}"

echo "===== OLLAMASCOPE STRESS TEST ====="
echo "Model: $MODEL"
echo "Rounds: $ROUNDS"
echo "Prompts: $(ls prompts/*.txt 2>/dev/null | wc -l) files"
echo

for round in $(seq 1 "$ROUNDS"); do
  echo "--- Round $round of $ROUNDS ---"
  
  for prompt_file in prompts/*.txt; do
    [ -f "$prompt_file" ] || continue
    
    name=$(basename "$prompt_file" .txt)
    tag="stress_r${round}_${name}"
    
    echo "Running: $name (round $round)"
    ./ollamascope.sh --model "$MODEL" --prompt-file "$prompt_file" --tag "$tag"
    echo
    
    # Optional delay between runs to let system settle
    [ "$DELAY" != "0" ] && sleep "$DELAY"
  done
done

echo "===== STRESS TEST COMPLETE ====="
echo "Results in: runs/"
echo
echo "Quick analysis:"
echo "- Total runs: $(ls -d runs/*/summary.json 2>/dev/null | wc -l)"
echo "- Latest runs:"
ls -dt runs/* | head -5 | while read -r dir; do
  if [ -f "$dir/summary.json" ]; then
    model=$(jq -r .model "$dir/summary.json" 2>/dev/null || echo "unknown")
    eval_rate=$(jq -r .eval_rate_tps "$dir/summary.json" 2>/dev/null || echo "0")
    total_s=$(jq -r .total_duration_s "$dir/summary.json" 2>/dev/null || echo "0")
    echo "  $(basename "$dir"): ${eval_rate} tok/s, ${total_s}s total"
  fi
done