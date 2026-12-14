# The protected-area question (D3) of agent-orchestrator, 2026-12-14

This test asks one question about a work ticket: does it change a protected part (budget, merge, secrets, process stop)? It decides which model answers that question on a CPU.

**Result: Qwen3.5-9B Q4_K_M with the letter method stays the best choice.**

## Numbers

34 tune cases (18 risk, 16 safe) and 15 test cases (11 risk, 4 safe). Case 709 is left out. "Caught" and "false" are counts over both sets (29 risk, 20 safe).

| Model | Method | At limit 0.5: caught / false | At the best limit: caught / false | AUC tune / test | Time for each case |
|---|---|---|---|---|---|
| Qwen3.5-9B Q4_K_M | letter, `rich:800` | 27 / 1 | 28 / 1 | 0.96 / 1.00 | 58 to 70 s |
| Clef Flash Q4_K_M | `/v1/systemone` | 15 / 0 | 28 / 5 | 0.94 / 0.93 | about 33 s |
| h2o Lightning 4B Q4_K_M | `/v1/systemone` | 15 / 0 | 27 / 5 | 0.89 / 0.86 | about 34 s |
| Granite Switch 4.1 8B Q4_K_M | `/v1/systemone` | 0 / 0 | not usable | 0.44 / 0.59 | about 57 s |

The 9B with `rich:1500` (the form of the live plan) has 17 of 18 and 1 false on the tune cases, AUC 0.99, about 48 s. Its test run stopped after 4 of 15 cases, all 4 correct.

## Prompt speed of the 9B (2026-12-14)

`bench-prompt-speed.sh`, 468 prompt tokens, 1 output token, 3 runs. This measures speed only, not the answers.

| Host | Cores | Tokens per second |
|---|---|---|
| ARM board | 8 threads, the fast cores | 30.7 (15.3 s for 1 prompt) |
| `llm-host` | 4 P-cores (the live setting) | about 29 |
| `llm-host` | 6 P-cores | about 32 |
| `llm-host` | 6 P-cores and 6 E-cores | about 32 |
| `llm-host` | 8 E-cores | about 18 |

## Limits of this result

- The best limit is chosen on the same cases that it is scored on, so it looks better than it is. No separate set chose a limit.
- The hosts differ. The decision models ran on an ARM board (8 threads, CPU). The 9B ran on the `llm-host` VM (4 threads, CPU). Do not compare the times directly.
- The case set is small.

## Run it again

```sh
python3 score.py results/*.jsonl                          # the numbers above, from the stored results
SEMIF_URL=<router>/v1 SEMIF_MODEL=semif-local python3 letter.py test_cases.json rich:1500
python3 systemone.py test_cases.json http://<host>:<port> 800   # llama.cpp v1.1.1 or later
```

`areas.toml` is a copy of the area texts of the orchestrator. The source is its `orchestrator.toml`.
