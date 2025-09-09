# ollamascope

A zero-friction "trigger + capture" wrapper for `ollama run`.  
It snapshots **per-run** LLM telemetry *and* lightweight system waveforms (GPU + CPU/RAM) so you can compare runs like an oscilloscope.

> ✅ No heavy stack required.  
> Uses only `ollama`, `nvidia-smi`, and `dstat`.  
> Now with **parallel stress testing** and **performance analysis** tools!

---

## What it captures

- **Ollama run log** (with `--verbose`): durations, token counts, rates
- **GPU metrics** (1s default): utilization, mem used/total, temp, power
- **CPU/RAM/Load** (1s default): via `dstat`
- **Metadata**: model, prompt, timestamps, system info
- **Summary JSON**: parsed stats extracted from the Ollama footer

All artifacts are grouped under `runs/<run_id>/`.

```

runs/
2025-09-09T10-12-33Z\_quasar\_gpt-oss-20b/
run.log
gpu\_metrics.csv
sys\_metrics.csv
prompt.txt
meta.txt
summary.json

````

---

## Quick start

```bash
# deps (Ubuntu/Debian)
sudo apt-get update
sudo apt-get install -y dstat jq

# clone or copy files
chmod +x *.sh

# set defaults (optional)
cp .env.example .env  # edit DEFAULT_MODEL="your-model:tag"

# simplest run
./ollamascope.sh --prompt "Explain the Fermi paradox in one paragraph."
```

> Tip: With `.env` configured, you don't need to specify `--model` every time!

---

## Usage

```bash
./ollamascope.sh --model <name[:tag]> [--prompt "<text>" | --prompt-file path]
                 [--interval 1] [--tag mylabel] [--outdir runs] [--no-gpu]
```

**Arguments**

* `--model` (required) — Ollama model identifier (e.g., `qwen2.5:7b-instruct`).
* `--prompt` — Inline prompt text.
* `--prompt-file` — Path to a file containing the prompt (mutually exclusive with `--prompt`).
* `--interval` — Sampling interval in seconds for GPU/CPU (default: `1`).
* `--tag` — Optional label to include in the run folder name.
* `--outdir` — Base output directory (default: `runs`).
* `--no-gpu` — Skip GPU capture (useful on CPU-only runs or if `nvidia-smi` not present).

**Examples**

```bash
# Inline prompt
./ollamascope.sh --model llama3.1:8b --prompt "Summarize recursion vs iteration."

# Prompt from file
./ollamascope.sh --model gpt-oss:20b --prompt-file prompts/factorial.md --tag warm-cache

# Different sampling interval
./ollamascope.sh --model qwen2.5:14b --prompt "Write a haiku" --interval 0.5
```

---

## Outputs (details)

* **run.log** — Raw `ollama run --verbose` output (model text + footer metrics).
* **gpu\_metrics.csv** — CSV from `nvidia-smi`:

  * columns: timestamp, index, utilization.gpu (%), utilization.memory (%), memory.used (MiB), memory.total (MiB), temperature.gpu (C), power.draw (W)
* **sys\_metrics.csv** — CSV from `dstat` (time, cpu breakdown, memory, load).
* **prompt.txt** — The exact prompt that was sent.
* **meta.txt** — System + environment snapshot (uname, GPU inventory, ollama list, etc.).
* **summary.json** — Minimal structured metrics, e.g.:

  ```json
  {
    "run_id": "2025-09-09T10-12-33Z_quasar_gpt-oss-20b",
    "model": "gpt-oss:20b",
    "hostname": "quasar",
    "start_ts_ms": 1757412753000,
    "end_ts_ms": 1757412759700,
    "total_duration_s": 6.7,
    "load_duration_s": 1.1,
    "prompt_eval_count": 85,
    "prompt_eval_rate_tps": 418.6,
    "eval_count": 1779,
    "eval_rate_tps": 92.1
  }
  ```

---

## Advanced tools

### Stress testing

```bash
# Single-threaded stress test with all prompts
./stress_test.sh  # uses DEFAULT_MODEL from .env

# Custom model and rounds
./stress_test.sh llama3.1:8b 3  # 3 rounds through all prompts
```

### Parallel testing

```bash
# Test with 2 concurrent requests (default)
./parallel_stress.sh

# Hammer with 4 parallel requests
./parallel_stress.sh gpt-oss:20b 4

# Multiple rounds with parallel execution
./parallel_stress.sh gpt-oss:20b 3 2  # 3 workers, 2 rounds
```

### Analysis

```bash
# Analyze all runs
./analyze.sh

# Filter specific runs
./analyze.sh "*parallel*"  # only parallel runs
./analyze.sh "2025-09-09*"  # specific date
```

### Cleanup

```bash
# Clean all runs (with confirmation)
./clean.sh

# Clean specific pattern
./clean.sh "*stress*"
```

---

## Configuration (.env)

Create a `.env` file to set defaults:

```bash
# Model defaults
DEFAULT_MODEL="gpt-oss:20b"
DEFAULT_INTERVAL="1"
DEFAULT_OUTDIR="runs"

# Stress test settings
DEFAULT_ROUNDS="1"
STRESS_DELAY="0"  # Seconds between runs

# Parallel test settings
DEFAULT_PARALLEL="2"  # Number of concurrent workers
```

---

## Prompt library

The `prompts/` directory contains test prompts for benchmarking:

- `simple.txt` - Quick math for baseline
- `reasoning.txt` - Logic puzzle
- `code_gen.txt` - Code generation task
- `creative.txt` - Creative writing (haiku)
- `long_context.txt` - Complex analysis task

Add your own prompts to test specific scenarios!

---

## Performance insights

From our testing with `gpt-oss:20b`:
- **Single request**: ~90-95 tok/s
- **2 parallel**: ~92-98 tok/s per request (minimal degradation!)
- **Token rates** stay consistent even under parallel load
- **GPU memory** and **temperature** are captured for correlation

---

## Notes & tips

* **Keep `--verbose` on.** The parser relies on Ollama's footer.
* **Cold vs warm**: Add a `--tag` like `cold` or `warm` to annotate runs.
* **GPU-only?** Use `--no-gpu` on CPU machines to avoid errors.
* **Parallel testing**: Start with 2-3 workers, monitor GPU memory before going higher.
* **Next step**: Feed the CSVs into pandas/matplotlib for visualization, or set up Grafana for real-time monitoring.

---

## License

MIT