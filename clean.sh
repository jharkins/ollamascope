#!/usr/bin/env bash
# Clean up ollamascope run artifacts
set -euo pipefail

# Load .env if exists
if [ -f .env ]; then
  set -a
  source .env
  set +a
fi

OUTDIR="${DEFAULT_OUTDIR:-runs}"
PATTERN="${1:-}"

if [[ -n "$PATTERN" ]]; then
  # Clean specific pattern
  echo "Cleaning runs matching: ${OUTDIR}/${PATTERN}"
  count=$(ls -d ${OUTDIR}/${PATTERN} 2>/dev/null | wc -l || echo 0)
  
  if [[ "$count" -eq 0 ]]; then
    echo "No runs found matching pattern: ${PATTERN}"
    exit 0
  fi
  
  echo "Found ${count} run(s) to remove"
  read -p "Are you sure? (y/N) " -n 1 -r
  echo
  
  if [[ $REPLY =~ ^[Yy]$ ]]; then
    rm -rf ${OUTDIR}/${PATTERN}
    echo "Removed ${count} run(s)"
  else
    echo "Cancelled"
  fi
else
  # Clean all runs
  if [[ ! -d "$OUTDIR" ]]; then
    echo "No runs directory found"
    exit 0
  fi
  
  count=$(ls -d ${OUTDIR}/*/ 2>/dev/null | wc -l || echo 0)
  
  if [[ "$count" -eq 0 ]]; then
    echo "No runs to clean"
    exit 0
  fi
  
  echo "This will remove ALL ${count} runs in ${OUTDIR}/"
  read -p "Are you sure? (y/N) " -n 1 -r
  echo
  
  if [[ $REPLY =~ ^[Yy]$ ]]; then
    rm -rf ${OUTDIR}/*
    echo "Removed ${count} run(s)"
  else
    echo "Cancelled"
  fi
fi