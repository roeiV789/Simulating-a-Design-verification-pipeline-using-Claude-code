# RTL Verification Pipeline — Implementation Plan

## Context
Automate a 3-stage RTL verification pipeline for `fifo.sv`, `alu.sv`, and `arbiter.sv`.
The Verification Manager (this Claude Code session) orchestrates three specialist agents
(DV Engineer → Test Engineer → FV Engineer) sequentially by stage, parallelizing
across all three modules within each stage. A `progress_report.md` is maintained
throughout and finalized with a design-team-facing summary.

---

## Output File Structure

```
C:\design_project\verification\
├── specs\
│   ├── fifo_spec.json
│   ├── alu_spec.json
│   └── arbiter_spec.json
├── testbenches\
│   ├── fifo_tb.sv
│   ├── alu_tb.sv
│   └── arbiter_tb.sv
├── fv_tests\
│   ├── fifo_fv.sv
│   ├── alu_fv.sv
│   └── arbiter_fv.sv
└── progress_report.md
```

---

## Pipeline Stages

### Stage 0 — Setup (Manager)
1. Create the four `verification/` subdirectories.
2. Initialize `progress_report.md` with a status table (all rows = "Pending").

### Stage 1 — Feature Extraction (DV Engineer × 3, parallel)
Spawn 3 `general-purpose` agents in a single message (run_in_background=false, parallel tool calls).

Each agent prompt includes:
- Full RTL source of its module
- Instruction: act as a DV engineer; extract and write `{module}_spec.json`
- JSON schema to produce:
  ```json
  {
    "module": "...",
    "parameters": [{"name":"","default":"","description":""}],
    "ports": [{"name":"","direction":"","width":"","description":""}],
    "clocking": {"edge":"posedge/negedge","reset":"active_low_async|none"},
    "functional_behavior": [...],
    "valid_ranges": {"signal": "range_description"},
    "edge_cases_to_watch": [...]
  }
  ```
- Write output to `C:\design_project\verification\specs\{module}_spec.json`

Manager updates `progress_report.md` before launch (→ "In Progress") and after
all three return (→ "Complete" or "Failed" with notes).

### Stage 2 — Testbench Generation (Test Engineer × 3, parallel)
Spawn 3 `general-purpose` agents after Stage 1 completes.

Each agent prompt includes:
- Full RTL source + corresponding `{module}_spec.json` content
- Instruction: act as a UVM architect; generate a self-checking SystemVerilog testbench
- Must cover: reset sequence, nominal operation, all `edge_cases_to_watch` from spec,
  boundary values (max/min data, full/empty conditions, simultaneous events)
- Write output to `C:\design_project\verification\testbenches\{module}_tb.sv`

Manager updates progress report before/after.

### Stage 3 — FV / Edge-Case Analysis (FV Engineer × 3, parallel)
Spawn 3 `general-purpose` agents after Stage 2 completes.

Each agent prompt includes:
- Full RTL source + testbench + spec
- Instruction: act as a Formal Verification expert; find logic flaws not covered by
  the testbench; write exactly **3 targeted SVA-style tests** that expose them
- Each test must be named, commented with the suspected flaw, and include the
  stimulus/assertion needed to trigger it
- Write output to `C:\design_project\verification\fv_tests\{module}_fv.sv`
- Also return a short plain-text findings summary (used in the progress report)

Manager updates progress report before/after.

### Stage 4 — Final Summary (Manager)
After all agents complete:
1. Read all `_fv.sv` files and agent findings summaries.
2. Append a **Final Summary** section to `progress_report.md`:
   - Per-module: confirmed logic flaws, recommended RTL fixes
   - Overall verdict: pass / needs rework
3. This section is addressed to the logic design team.

---

## Progress Report Format

```markdown
# Verification Progress Report
_Last updated: <stage>_

## Per-Module Status

| Module     | DV Engineer | Test Engineer | FV Engineer |
|------------|-------------|---------------|-------------|
| fifo.sv    | Pending     | Pending       | Pending     |
| alu.sv     | Pending     | Pending       | Pending     |
| arbiter.sv | Pending     | Pending       | Pending     |

## Stage Notes
### Stage 1 — Feature Extraction
...
### Stage 2 — Testbench Generation
...
### Stage 3 — FV Analysis
...

## Final Summary (Design Team)
### fifo.sv
...
### alu.sv
...
### arbiter.sv
...
```

---

## Known RTL Suspects to Seed into Agent Prompts
These observations from reading the RTL will be included in agent context so
findings are well-targeted:

| Module | Suspect |
|--------|---------|
| `fifo.sv` | `r_data` is registered — 1-cycle read latency; what happens on simultaneous `w_en`+`full` and `r_en`+`empty`? `count` wraps if both conditions misfire. |
| `alu.sv` | `overflow` flag only fires for ADD (`op==3'b000`), not SUB. SLT assigns a 1-bit literal into a `WIDTH`-bit result (upper bits always 0 — is that intentional?). |
| `arbiter.sv` | `case(1'b1)` with modulo indexing may not be synthesizable on all tools. Self-grant (`req[pointer]`) has lowest priority — verify starvation behavior when pointer never advances. |

---

## Critical Files
- `C:\design_project\fifo.sv`
- `C:\design_project\alu.sv`
- `C:\design_project\arbiter.sv`
- `C:\design_project\verification\progress_report.md` (created at runtime)
