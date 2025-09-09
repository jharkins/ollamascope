#!/usr/bin/env bash
# Quick analysis of ollamascope runs
set -euo pipefail

# Parse args
PATTERN="${1:-*}"  # Filter pattern for run directories

echo "===== OLLAMASCOPE RUN ANALYSIS ====="
echo

# Check for jq
if ! command -v jq >/dev/null 2>&1; then
  echo "Warning: jq not found, showing basic stats only"
  ls -dt runs/${PATTERN}/summary.json 2>/dev/null | head -10 | while read -r f; do
    echo "$(dirname "$f")"
  done
  exit 0
fi

# Collect all matching runs
runs=($(ls -d runs/${PATTERN}/summary.json 2>/dev/null | sort -r))

if [ ${#runs[@]} -eq 0 ]; then
  echo "No runs found matching: runs/${PATTERN}/summary.json"
  exit 1
fi

echo "Found ${#runs[@]} runs matching pattern: ${PATTERN}"
echo

# Summary table
echo "Recent runs (sorted by time):"
echo "----------------------------"
printf "%-30s %8s %8s %8s %8s\n" "RUN_ID" "TOTAL_S" "EVAL_TPS" "PROMPT_TPS" "TOKENS"

for run in "${runs[@]:0:20}"; do  # Show max 20 most recent
  dir=$(dirname "$run")
  id=$(basename "$dir" | cut -c1-30)
  
  total_s=$(jq -r '.total_duration_s // 0' "$run")
  eval_rate=$(jq -r '.eval_rate_tps // 0' "$run")
  prompt_rate=$(jq -r '.prompt_eval_rate_tps // 0' "$run")
  eval_count=$(jq -r '.eval_count // 0' "$run")
  
  printf "%-30s %8.1f %8.1f %8.1f %8d\n" \
    "$id" "$total_s" "$eval_rate" "$prompt_rate" "$eval_count"
done

echo
echo "Statistics across all runs:"
echo "---------------------------"

# Calculate aggregates
total_s_avg=$(jq -s 'map(.total_duration_s // 0) | add/length' "${runs[@]}")
eval_rate_avg=$(jq -s 'map(.eval_rate_tps // 0) | add/length' "${runs[@]}")
eval_rate_max=$(jq -s 'map(.eval_rate_tps // 0) | max' "${runs[@]}")
eval_rate_min=$(jq -s 'map(.eval_rate_tps // 0) | min' "${runs[@]}")

printf "Avg total duration: %.1f seconds\n" "$total_s_avg"
printf "Eval rate: min=%.1f avg=%.1f max=%.1f tok/s\n" \
  "$eval_rate_min" "$eval_rate_avg" "$eval_rate_max"

# Group by model
echo
echo "By model:"
echo "---------"
jq -rs 'group_by(.model) | 
  map({
    model: .[0].model, 
    count: length,
    avg_eval_rate: (map(.eval_rate_tps // 0) | add/length),
    avg_duration: (map(.total_duration_s // 0) | add/length)
  }) | 
  .[] | 
  "\(.model): \(.count) runs, \(.avg_eval_rate | round) tok/s avg, \(.avg_duration | round)s avg"' \
  "${runs[@]}"