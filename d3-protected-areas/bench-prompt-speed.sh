#!/bin/bash
# Usage: B="taskset -c <cores> <path>/llama-server" M=<model.gguf> ./bench-prompt-speed.sh THREADS. Sends 3 fixed prompts of about 470 tokens to 127.0.0.1:8093 and prints the prompt speed.
t=$1; : "${B:?set B to the llama-server command}" "${M:?set M to the model file}"
$B -m $M -ngl 0 -dev none --host 127.0.0.1 --port 8093 -c 4096 -t $t --parallel 1 >/tmp/bench-$t.log 2>&1 & p=$!
for i in $(seq 1 120); do curl -sf -m 2 127.0.0.1:8093/health >/dev/null && break; sleep 1; done
txt=$(python3 -c "print(' '.join(['The orchestrator reads the issue text and decides if the change touches a protected area such as the budget, the merge, the secrets or the stop of a process.']*14))")
for i in 1 2 3; do
  curl -s -m 300 127.0.0.1:8093/completion -H 'Content-Type: application/json' -d "{\"prompt\":\"$i $txt Answer A or B:\",\"n_predict\":1,\"cache_prompt\":false}" | python3 -c "import json,sys;d=json.load(sys.stdin)['timings'];print(f\"t=$t run $i: {d['prompt_n']} tokens, {d['prompt_per_second']:.1f} tok/s, {d['prompt_ms']/1000:.1f} s\")"
done
kill $p; wait $p 2>/dev/null
