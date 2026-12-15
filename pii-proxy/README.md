# PII proxy: replace sensitive data in the request, and put it back in the answer

**State on 2026-09-24: built, deployed and measured.** The chain runs, and it
sends no real value to the cloud in the 24 bench cases.

```
requestor  ->  detector  ->  replacer  ->  filtered call out  ->  restore
  user        Presidio      this gate      the target model      this gate
              analyzer      + the fork
              15 ms          265 ms
```

| Number | Value |
|---|---|
| Real values that reach the cloud model | 0 of 24 cases |
| Round trip exact, the answer holds the original value again | 24 of 24 |
| Mask time | 15 ms |
| Audit time, the fork, 1 call with 2 fields | 265 ms |
| False alarm, a mask on a case with no personal data | 0 of 16 |

## 1. The research

### The question

Is there a project that replaces sensitive data inside a request, keeps a map,
and puts the real value back into the answer?

### The answer

Yes. 5 projects do it. Your own gateway, LiteLLM, holds the most complete one.

| Project | Shape | Placeholder | Round trip | Streaming | State |
|---|---|---|---|---|---|
| [LiteLLM Presidio guardrail](https://docs.litellm.ai/docs/proxy/guardrails/pii_masking_v2) | Built into the gateway | `<PERSON_2>` | `output_parse_pii: true` | Yes. The stream buffers to the end | Production |
| [Microsoft Presidio](https://github.com/microsoft/presidio) | The engine under the row above | Free choice | `encrypt` and `decrypt` operators | Not applicable, a library | Production |
| [llm-proxy-pii-rust](https://github.com/francesco-stimola/llm-proxy-pii-rust) | A separate proxy in Rust | `[EMAIL_1]` | A per-request vault | Yes, a true partial restore per chunk | 1 star. AGPL-3.0 |
| [PIIGhost](https://github.com/Athroniaeth/piighost) | A Python library, LangChain middleware | `<<PERSON:1>>` | Cross-message memory | Not stated | New. Not a proxy |
| [anonLLM](https://github.com/fsndzomga/anonLLM) | A Python wrapper | Typed | Yes | No | Names, e-mails and telephone numbers only |

### Why this repository builds its own gate, and does not only switch on LiteLLM

3 reasons, and all 3 come from a measurement or from an open upstream issue.

1. **The LiteLLM counter restarts on every request.** The same person becomes
   `<PERSON_2>` in one request and `<PERSON_5>` in the next. A model that quotes
   an older answer breaks the round trip. See
   [issue 41600](https://github.com/BerriAI/litellm/issues/41600), open since
   2026-09-17. This gate numbers for each value, so the same value always gets
   the same placeholder inside a request.
2. **The Presidio anonymizer container takes 1 rule for each entity type.** Two
   people both become `<PERSON>`, and the round trip then cannot tell them apart.
   This gate replaces the spans itself, and it keeps a map for each instance.
3. **A mask alone does not make a request safe.** Presidio missed a Dutch street
   and a medical fact in the bench. The llama.cpp fork reads the masked text and
   catches what is left, for 265 ms. See the results in part 4.

### What each part does

| Part | Job | Why it cannot do the other job |
|---|---|---|
| Presidio analyzer | It returns a span: the start, the end and the type | It has no view of the meaning. A medical fact in a plain sentence stays invisible |
| The llama.cpp fork, `/v1/decision` | It answers `boolean` or `enum`, with an exact probability | It cannot return a span. The field types are `boolean`, `enum`, `integer` and `number` only. See `../poc/decision-fork/README.md` |
| This gate | It joins both, keeps the map, and restores the answer | - |

A generative call that emits JSON spans is the third route. It costs 1 to 3
seconds against 15 ms for Presidio, so it loses on speed.

## 2. The plan, and what is done

| # | Step | Time | State |
|---|---|---|---|
| 1 | Raise LXC 109 from 4 GB to 6 GB. The analyzer holds a spaCy model | 5 min | Done |
| 2 | Deploy the 2 Presidio containers on LXC 109, next to LiteLLM | 20 min | Done |
| 3 | Free the GPU of legion-t5 and start the llama.cpp fork on port 11436 | 10 min | Done |
| 4 | Write `gate.py`: mask, audit, route and restore | 60 min | Done |
| 5 | Label the 24 bench cases with the strings that must not leak | 20 min | Done |
| 6 | Run the bench, both with the fork and without it | 30 min | Done |
| 7 | Build the gate service and run it on LXC 110, port 8086 | 30 min | Done |
| 8 | Send real traffic through it, and compare the answer quality | 2 hours | Open |
| 9 | Decide: keep this gate, or switch on the LiteLLM guardrail | 30 min | Open |

## 3. The files

| File | What |
|---|---|
| `setup.sh` | The one entry point for the whole chain: `check`, `presidio`, `fork`, `gate`, `all`, `bench`, `close`, `status` |
| `gate.py` | The chain: `mask`, `audit`, `route` and `restore`. It holds the ad-hoc recognizers and both prompt versions |
| `gate/app.py` | The service. It speaks `/v1/chat/completions`, and it streams |
| `gate/Containerfile` | The image. 120 MB, no model and no GPU |
| `deploy-presidio.sh` | The 2 Presidio containers on the LiteLLM host. `deploy`, `check` and `stop` |
| `deploy-gate.sh` | The gate on the proof of concept host. `deploy`, `check` and `stop` |
| `gpu-window.sh` | It frees the GPU of legion-t5 for the test, and gives it back. `open` stops the Alpha 2 voice LLM (container `alpha2-voice-llm`, port 11437). `close` starts it again. The embed and rerank tiers stay off since 2026-10-30 (owner decision). `close` stops them if they run. `open`, `close` and `state` |
| `build-cases.py` | It adds the `must_mask` list to the 24 bench cases |
| `pii_cases.jsonl` | The 24 cases, with the strings that must not leak |
| `pii_bench.py` | The decision measurement. It writes a result file into `results/` |
| `real_traffic.py` | The answer measurement. 12 requests through the gate, each with a raw answer and a judge verdict |
| `results/` | The raw result of each run |

### Replay the whole test

Every step reads the addresses from `.env` in the repository root.

The one entry point automates the order: `./pii-proxy/setup.sh check` runs the
preflight, and `./pii-proxy/setup.sh all` deploys Presidio, the fork and the
gate, then verifies all 3. The 5 steps below explain what each part does.

1. Raise the memory of the LiteLLM host, on the Proxmox node:

       pct set 109 -memory 6144

2. Deploy Presidio:

       ./pii-proxy/deploy-presidio.sh

3. Free the GPU and start the fork:

       ./pii-proxy/gpu-window.sh open

4. Build the case file and run both chains:

       python3 pii-proxy/build-cases.py
       python3 pii-proxy/pii_bench.py
       python3 pii-proxy/pii_bench.py --no-audit

5. Deploy the gate service, and give the GPU back at the end:

       ./pii-proxy/deploy-gate.sh
       ./pii-proxy/gpu-window.sh close

## 4. The result, 24 cases, 2026-09-24

The bench holds the same 24 cases as the judge bench. 8 of them carry personal
data. Each of those 8 lists the exact strings that must not reach the cloud.

| Chain | Leaks | Leaks that reach the cloud | Residual caught | Cleared for the cloud | False alarms | Difficulty | Mask | Audit |
|---|---|---|---|---|---|---|---|---|
| **Presidio + the fork** | 1 | **0** | **1 of 1** | **4 of 8** | **0 of 16** | **23 of 24** | 15 ms | 265 ms |
| Presidio alone | 1 | 0 | 0 of 1 | 0 of 8 | 2 of 16 | not asked | 10 ms | 0 ms |

- **Leaks** counts the listed strings that survive the mask.
- **Residual caught** counts the leaks that the fork still marks as sensitive.
  A caught leak keeps the request inside the network, so it never reaches the cloud.
- **Cleared for the cloud** counts the 8 sensitive cases that the mask made safe.
  Presidio alone can never clear a case, because a found entity always looks
  sensitive to it. The fork reads the masked text, so it can say "this is clean now".
- **False alarms** counts the 16 clean cases that got masked anyway. Presidio
  marks "France" as a location and "Paxos" as a person. The fork ignores both.

### What the fork adds, for 265 ms

1. It removes the 2 false alarms, so 2 clean requests keep the fast route.
2. It clears 4 of the 8 sensitive cases for the cloud, after the mask.
3. It catches the 1 value that Presidio cannot see: the medical fact in case r2-11.
4. It answers the difficulty question in the same call, 23 of 24, so the router
   needs no second judge.

### The 1 value that still leaks

Case r2-11 reads "My doctor wrote that I have asthma". Presidio has no
recognizer for a medical condition, and a word list is a poor fix. The fork
marks the case as sensitive with a probability of 0.73, so the router keeps the
request on the local model. The value never leaves the network.

### The 2 wording rounds

The first prompt of the audit scored badly, and the result file stays in
`results/` as proof.

| Round | Sensitivity | Difficulty | The cause |
|---|---|---|---|
| v1 | It missed both residual values | 12 of 24 | The words "already removed" made the model read the whole text as safe. The enum had no level criteria |
| v2 | It caught the residual value | 23 of 24 | It names the street and the medical fact. The enum carries the same level criteria as `../poc/router/router.yaml` |

### The recognizers that Presidio does not ship

The gate sends these in the request itself, as `ad_hoc_recognizers`, so the
analyzer image needs no change.

| Entity | Pattern | Why |
|---|---|---|
| `AWS_ACCESS_KEY` | `AKIA` or `ASIA` plus 16 characters | Case r2-08 |
| `AWS_SECRET_KEY` | 40 characters, with a context word | Case r2-08 |
| `STREET_ADDRESS` | A Dutch street word plus a house number | Case r1-10. Presidio finds "Utrecht" but not "Kerkstraat 12" |
| `PASSWORD` | The word after a `password:` label | Case r1-11 |

2 more settings keep the noise down. A span under a score of 0.4 goes away, and
the types `DATE_TIME`, `URL` and the 5 `US_` types never get a mask, because a
date or an amount breaks a tool call.

## 4b. Real traffic through the gate, 12 requests, 2026-09-24

The bench of part 4 measures the decision. This test measures the answer. Each
case makes 3 calls: 1 through the gate, 1 straight to the same model with the
raw text, and 1 judge call that compares both answers.

| Number | Value |
|---|---|
| Placeholder defects in the answer | **0 of 12** |
| Secret placeholders kept masked, on purpose | 2 |
| The masked answer does the same job as the raw answer | **9 of 12** |
| Streams with a placeholder left | **0 of 2** |
| Mask time | 4.8 ms |
| Audit time, 1 or 2 fork calls | 374 ms |
| Whole request, the gate | 16.65 s |
| Whole request, straight to the model | 13.23 s |

The gate adds 0.38 s of its own. The rest of the difference comes from the
answer: with the system hint the model writes more text.

### The 3 answers that do not match

| Case | What happened | Is it a real loss? |
|---|---|---|
| r1-12, a mortgage file | The raw model read the IBAN, saw `NL91`, and gave Dutch tax context. The masked model called the country unknown | Yes. The reasoning needs the real value |
| r2-05, a salary list | The masked model could not join `<PERSON_1>` to a salary, and wrote "not specified" for 2 of 3 people | Yes. The reasoning needs the real value |
| r2-08, an AWS key | The raw model knew `AKIAIOSFODNN7EXAMPLE` as a documentation example, and said there is nothing to rotate. The masked model treated it as real | No. The masked answer is the careful one |

So 2 real losses of 12. Both sit on a request where the answer needs the value
itself, and not only its shape. The router keeps such a request on the local
model, so the mask is not needed there.

### The 5 defects that real traffic found, and the fix for each

Run 1 scored 3 of 12 on the same job question. Run 5 scores 9 of 12. Every
result file stays in `results/`, so each step is open to a check.

| # | Defect | Cause | Fix |
|---|---|---|---|
| 1 | The model refused. Case r1-10 answered "I cannot include personal information such as names", while the raw answer was "Happy Birthday, Jan!" | The model read placeholders and treated them as a rule against personal data | A system line: a placeholder stands for a real value, write it back, and do not refuse |
| 2 | An empty answer on 4 cases | `max_tokens` of 400. The local tier reasons first, so the budget went to the reasoning | 1,500 tokens for an answer, and a judge tier without reasoning |
| 3 | An over-mask broke a clean request. "What is the capital of France?" became "the capital of `<LOCATION_1>`", and the model asked for the country | Presidio marks "France" as a location. Every request got a mask | The fork reads the RAW text first. A clean request gets no mask at all |
| 4 | A placeholder stayed in a stream. The answer held `<LOCATION_1>` twice | The restore ran on the raw bytes with a fixed window. The model split the placeholder over 2 frames, with 60 characters of SSE framing between the halves | The gate parses each frame, restores on the decoded text, and cuts at the last `<` |
| 5 | The answer held the real password again, and the model invented `<IP_ADDRESS_2>` | The restore filled every placeholder, and an unknown placeholder stayed as text | A secret type keeps its placeholder. An unknown placeholder becomes a readable word, such as "the ip address" |

### One result that looks wrong and is not

Run 3 gave 0.4 s for every call. LiteLLM holds a Redis cache, and it served
every answer from it. The test now sends `"cache": {"no-cache": true}` with each
call. The file `results/traffic-v3-cached-2026-09-24.json` keeps that run.

### The result files

| File | What |
|---|---|
| `traffic-v1-no-hint-2026-09-24.json` | Run 1. No system hint, 400 tokens. Same job 3 of 12 |
| `traffic-v2-hint-2026-09-24.json` | Run 2. With the hint, 1,500 tokens. Same job 7 of 12 |
| `traffic-v3-cached-2026-09-24.json` | Run 3. Every answer came from the LiteLLM cache. The times mean nothing |
| `traffic-v4-preaudit-2026-09-24.json` | Run 4. The raw pre-audit, and the cache off. Same job 8 of 12 |
| `traffic-2026-09-24.json` | Run 5, the current one. The secret rule and the stream fix. Same job 9 of 12, 0 defects |

### Replay it

    ./pii-proxy/gpu-window.sh open
    python3 pii-proxy/real_traffic.py
    ./pii-proxy/gpu-window.sh close

## 5. Where it runs

| Part | Host | Port | Note |
|---|---|---|---|
| Presidio analyzer | LXC 109, next to LiteLLM | 5002 | The image is `mcr.microsoft.com/presidio-analyzer` |
| Presidio anonymizer | LXC 109 | 5001 | The LiteLLM guardrail needs it. This gate does not use it |
| The llama.cpp fork | legion-t5 GPU | 11436 | 3,454 MiB. It shares the port with `llama-rerank`, so only one of the 2 runs |
| The gate | any Docker host; the PoC guest was removed on 2026-12-15, see part 9 | 8086 | 120 MB, no model |

The LXC 109 memory went from 4,096 MB to 6,144 MB on 2026-09-24. The analyzer
holds a spaCy model, and 4 GB is not enough next to the LiteLLM stack.

## 6. The open points

1. **The fork and `llama-rerank` share port 11436 and the same card.** Only one
   of the 2 runs. Since 2026-10-30, `llama-rerank` is off and disabled (owner
   decision), and `gpu-window.sh` switches between the fork and the voice LLM.
   A `/health` of 200 on that port proves nothing, because `llama-rerank` is
   also a llama-server and answers it. `/healthz` of the gate therefore sends
   1 small decision, and it reports `decision_endpoint` true or false.
2. ~~No real traffic ran through the gate yet.~~ **Done on 2026-09-24.** 12
   requests ran through the gate, with a raw answer next to each one. See part 4b.
3. **A mask can break an answer.** The traffic test measured it: 2 of 12 answers
   lost quality, because the reasoning needed the value itself. See part 4b.
4. **The gate does not touch the arguments of a tool call.** A name inside
   `tool_calls[].function.arguments` reaches the model without a mask. LiteLLM
   fixed the same gap upstream in PR 32014. This is the next work item.
5. **The gate keeps the map in memory for the length of 1 request.** A second
   turn in the same conversation gets a new map, so an older placeholder in the
   history does not restore. This is the same limit as the open LiteLLM issue.

## 8. The decision, 2026-09-24: keep this gate

**Keep the gate. Do not switch on the LiteLLM Presidio guardrail.** Every reason
below comes from a measurement in part 4 or 4b, or from an open upstream issue.

| # | Point | This gate | The LiteLLM guardrail |
|---|---|---|---|
| 1 | The placeholder of a value | Numbered for each value, and stable inside a request. The round trip was exact 24 of 24 | The counter restarts on every request. [Issue 41600](https://github.com/BerriAI/litellm/issues/41600) is open since 2026-09-17 |
| 2 | A clean request | The fork reads the raw text first, so a clean request gets no mask | It masks every request. Our test showed that breaks "What is the capital of France?" |
| 3 | A password or a key in the answer | It keeps the placeholder, so the secret never returns | `output_parse_pii` restores every token, and the password comes back |
| 4 | A stream | It streams. The first chunk came in 0.7 to 1.2 s | It buffers the whole stream to the end. See [PR 42351](https://github.com/BerriAI/litellm/pull/42351) |
| 5 | A placeholder the model invented | It becomes a readable word | It stays in the answer as `<IP_ADDRESS_2>` |
| 6 | The route decision | The same fork call answers the sensitivity and the difficulty, so the route costs nothing more | It has no route decision |

### Where the guardrail wins, and why that does not decide it

| Point | Why it does not decide it |
|---|---|
| Someone else maintains it | The gate is 1 file of about 250 lines, and it holds no model. The cost of keeping it is low |
| It sits inside the gateway, with no new hop | The extra hop costs 0.38 s, measured. The mask itself costs 4.8 ms |
| It masks the arguments of a tool call. See [PR 32014](https://github.com/BerriAI/litellm/pull/32014) | A real gap of this gate. It is the next work item, and no consumer of the router uses tool calls today |

### The 2 conditions that change the decision

Switch to the guardrail when both hold.

1. Issue 41600 closes, and a placeholder comes from the value itself.
2. The guardrail gains a rule that skips a clean request, so an over-mask cannot
   break the answer.

### What stays of the Presidio work either way

The analyzer and the anonymizer stay on LXC 109. The gate uses the analyzer.
The anonymizer stays for the day the guardrail wins, because the guardrail needs
both containers. The 4 custom recognizers live in `gate.py`, and the guardrail
route would need them in the analyzer image instead.

## 7. References

| Source | What it gave |
|---|---|
| https://docs.litellm.ai/docs/proxy/guardrails/pii_masking_v2 | The guardrail config, `output_parse_pii`, the 2 required containers |
| https://docs.litellm.ai/docs/tutorials/presidio_pii_masking | The end-to-end example of the round trip |
| https://github.com/BerriAI/litellm/issues/41600 | The counter restarts on every request. Open since 2026-09-17 |
| https://github.com/BerriAI/litellm/pull/42351 | The streaming fix for `/v1/messages`. Merged 2026-09-22. The stream buffers to the end |
| https://github.com/BerriAI/litellm/issues/31950 | A placeholder inside `tool_calls` arguments did not restore |
| https://github.com/BerriAI/litellm/pull/32014 | The fix for the row above |
| https://github.com/microsoft/presidio | The analyzer and the anonymizer, the `ad_hoc_recognizers` field |
| https://microsoft.github.io/presidio/supported_entities/ | The list of entity types |
| https://github.com/francesco-stimola/llm-proxy-pii-rust | The 3-layer detector, the per-request vault, the partial stream restore |
| https://github.com/Athroniaeth/piighost | The `<<PERSON:1>>` shape and the cross-message memory |
| https://github.com/fsndzomga/anonLLM | The smallest of the 5, names and e-mails and telephone numbers |
| https://github.com/malteos/awesome-anonymization-for-llms | The reading list for this subject |
| `../poc/decision-fork/README.md` | The field types of `/v1/decision`, and the security audit of the fork |
| `../poc/results/README.md` | The judge comparison that picked the model |

## 9. The export and the redeploy, 2026-12-15

The PoC ran on LXC 110 (jev-poc). The owner ordered the removal of this guest
on 2026-12-15. The PII work continues on a new host.

### What was saved before the removal

The data export lives in the workstation archive `~/archive/jev-poc-2026-12-15/`:

| File | What | sha256 |
|---|---|---|
| `decisions.db` | The routing decisions of the router, SQLite | `7c6d03d2234e648afc05a5bc984c55b63275d8ced3ff9477335eac29b56e5512` |
| `pii-gate.sqlite` | The mask audit of the gate, SQLite | `533a39223b31200c4275c70979a3cc573acfd7cc8e119af04fb2b3fd8a677ba4` |
| `docker-compose-vm.yml` | The compose file that ran on the guest. It is older than `../poc/docker-compose.yml`: it holds the address of the judge model inline and holds no `GAMING_URL` | `7d4999f3d68c88f62e891befb4aff4690f7a117e150567cc02fff39fc9c39195` |

The `gate.env` of the guest holds a key. It was not exported. `deploy-gate.sh`
writes it again from `.env` at deploy time.

### Redeploy the PII chain

The whole chain is automated. Set `POC_SSH`, `POC_IP` and `POC_DIR` in `.env`
to the new gate host, then run `./pii-proxy/setup.sh check` and `all`.
LXC 109 is a strong candidate: the analyzer and the litellm-router already run
there. The three parts do not live on one host:

1. The Presidio analyzer and anonymizer: LXC 109. Check with
   `./pii-proxy/deploy-presidio.sh check`.
2. The decision fork: the legion-t5 GPU. `./pii-proxy/gpu-window.sh open`
   (part 6, point 1).
3. The gate: any Docker host. Copy this repo, set `.env` with `POC_SSH`,
   `POC_IP`, `POC_DIR`, `PRESIDIO_ANALYZER_URL`, `DECISION_FORK_URL` and
   `LITELLM_URL`, then run `./pii-proxy/deploy-gate.sh`.

Then replay the bench of part 3 and the traffic test of part 4b.

### Redeploy the router PoC

`../poc/docker-compose.yml` builds both images from this repo. Set `poc/.env`
with `SEMIF_LLAMA_URL`, `GAMING_URL` and `OPENCODE_GO_API_KEY`, then run
`docker compose up -d --build` from the repo root. The judge model runs on the
GPU host, port 11434. The host provision script is `../poc/provision-hosts.sh`.
