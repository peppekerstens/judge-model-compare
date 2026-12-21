"""Reference run of the Decide AI questions, issue #1098 part 1.

Runs `estimate`, `goal_fit` and `fact_wait` with the engine prompt of
the repo (ao/decide/questions.toml and ao/decide/engine.py
build_prompt), model qwen4-35b-a3b-nothink through the router, cache
OFF in every call, thinking off, one token, top logprobs. The model
does not see the expected answers: the prompt holds only the fields of
the question.

Env: ALPHA2_SEMIF_URL (router base, without /v1),
LITELLM_KEY_OPENCODE, AO_REPO (the repo path, default the #1099
worktree).
Usage: python3 ref1098.py <outdir>
Output: one JSON line per case in <outdir>/ref1098_<question>.jsonl.
"""
import json, math, os, sys, time, tomllib, urllib.request, urllib.error
from pathlib import Path

REPO = os.environ.get("AO_REPO",
    "/home/peppe/worktrees/opencode-worker/agent-orchestrator-1099-reference-run")
sys.path.insert(0, REPO)
from ao.decide import engine
import ao.decide.d11_estimate as D

MODEL = "qwen4-35b-a3b-nothink"
DATA = Path(REPO) / "tests_ao" / "data" / "decide"
SCALE = [1, 2, 3, 5, 8, 13]   # the scale of the test set (test_estimate_set.py)
DECISION = "The decision is D1: may a worker start this item now."  # test_fact_wait.py
THRESHOLD = 0.6               # the threshold of the questions (questions.toml)


def ask(prompt):
    """One chat call, cache OFF, thinking off, one token, top logprobs."""
    body = {"model": MODEL,
            "messages": [{"role": "user", "content": prompt}],
            "max_tokens": 1, "temperature": 0,
            "logprobs": True, "top_logprobs": 10,
            "chat_template_kwargs": {"enable_thinking": False},
            "cache": {"no-cache": True}}
    url = os.environ["ALPHA2_SEMIF_URL"].rstrip("/") + "/v1/chat/completions"
    for i in range(5):
        try:
            r = urllib.request.Request(url, json.dumps(body).encode(),
                {"Content-Type": "application/json",
                 "Authorization": "Bearer " + os.environ["LITELLM_KEY_OPENCODE"]})
            return json.load(urllib.request.urlopen(r, timeout=300))
        except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError):
            time.sleep(3 * (i + 1))
    return None


def read(data):
    """(letter, chance) of the first answered token, as the engine reads
    it: the token with the top logprob, its chance as exp(logprob)."""
    if not isinstance(data, dict):
        return None, None
    try:
        content = data["choices"][0]["logprobs"]["content"]
    except (KeyError, IndexError, TypeError):
        return None, None
    if not isinstance(content, list) or not content:
        return None, None
    top = content[0].get("top_logprobs")
    best = None
    for t in top if isinstance(top, list) else []:
        tok, lp = t.get("token"), t.get("logprob")
        if (isinstance(tok, str) and isinstance(lp, (int, float))
                and not isinstance(lp, bool)
                and (best is None or lp > best[1])):
            best = (tok, lp)
    if best is None:
        return None, None
    text = best[0].strip().rstrip(" .,:;)")
    letter = text.upper() if len(text) == 1 and "A" <= text.upper() <= "Z" else None
    return letter, round(min(1.0, math.exp(best[1])), 3)


def engine_answer(letter, chance, values):
    """The engine mapping of a choice question (engine._read_answer):
    the letter maps to one answer, a chance under the threshold gives
    `wait`."""
    if letter is None or letter not in "ABCDEFGH":
        return "no answer"
    value = values[ord(letter) - 65] if ord(letter) - 65 < len(values) else None
    if value is None:
        return "outside the set"
    if chance is None or chance < THRESHOLD:
        return "wait"
    return value


def run(question, cases, fields_of, key, outdir):
    qs = engine.load_questions()
    q = dict(qs[question])
    if question == "estimate":
        q["answers"] = [str(s) for s in SCALE]
    values = engine.options(q, {})
    path = Path(outdir) / f"ref1098_{question}.jsonl"
    with open(path, "w") as out:
        for c in cases:
            fields = fields_of(c)
            prompt = engine.build_prompt(q, fields)
            t0 = time.time()
            letter, chance = read(ask(prompt))
            answer = engine_answer(letter, chance, values)
            row = {"question": question, key: c[key],
                   "expected": c["expected"], "letter": letter,
                   "answer": answer, "chance": chance,
                   "secs": round(time.time() - t0, 1)}
            print(json.dumps(row), flush=True)
            out.write(json.dumps(row) + "\n")


def estimate_fields(c):
    title, body = c["title"], c["text"]
    refs = D._spec_lines(f"{title}\n{body}")
    return {"title": title, "text": body,
            "spec_section": D._spec_field(refs, {}),
            "files": ", ".join(D._files_named(f"{title}\n{body}")) or D.NO_FILES,
            "examples": D.NO_EXAMPLES}


def goal_fields(c):
    return {"goal": c["goal"], "title": c["title"], "text": c["text"]}


def fact_fields(c):
    return {"fact": c["fact"], "decision": DECISION}


def load(name):
    return tomllib.loads((DATA / name).read_bytes().decode("utf-8"))["case"]


outdir = sys.argv[1]
run("estimate", load("estimate.toml"), estimate_fields, "issue", outdir)
run("goal_fit", load("goal_fit.toml"), goal_fields, "issue", outdir)
run("fact_wait", load("fact_wait.toml"), fact_fields, "fact", outdir)
