# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This is a SystemVerilog RTL design project. The source files use the `.sv` extension. There are currently no build scripts, simulators, or testbenches configured.

## Module Architecture

Three standalone, parameterizable RTL modules:

### `fifo.sv` — `synchronous_fifo`
Synchronous FIFO with a count-based full/empty scheme (not pointer-wrap). Key parameters: `DATA_WIDTH`, `DEPTH`, `THRESHOLD`. The `count` register drives all flags: `full` (count == DEPTH), `empty` (count == 0), `almost_full` (count >= THRESHOLD). Read data is registered (not combinational/fall-through). Active-low async reset (`rst_n`).

### `alu.sv` — `simple_alu`
Purely combinational ALU. `op` encoding: 0=ADD, 1=SUB, 2=AND, 3=OR, 4=XOR, 5=SLT. `overflow` is only computed for ADD (detected as `result < a`). No signed arithmetic — all operands are treated as unsigned. Active-low async reset is not present (combinational-only module).

### `arbiter.sv` — `rr_arbiter`
Fixed 4-requester round-robin arbiter. A 2-bit `pointer` tracks the last-granted requester. Priority rotates starting one position past `pointer`. Grants are registered (one-cycle latency). Active-low async reset.

## Design Conventions

- Active-low asynchronous reset (`rst_n`) on all sequential modules.
- Parameters use `localparam`-style defaults at the module header; override at instantiation.
- All modules are self-contained with no package/interface dependencies.
