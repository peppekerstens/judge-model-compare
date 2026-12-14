"""D3 on a native decision model: POST /v1/systemone. Args: cases.json base_url cut."""
import json, sys, time, tomllib, urllib.request
cases, url, cut = json.load(open(sys.argv[1])), sys.argv[2], int(sys.argv[3])
proj = tomllib.loads(open(__file__.rsplit("/", 1)[0] + "/areas.toml").read())["protected"]["areas"]
def desc(a):
    t = proj[a]; return t["description"] + " Files: " + ", ".join(t.get("paths", [])) + ". Words: " + ", ".join(t.get("keywords", [])) + "."
Q = {f"area_{a}": {"type": "noul",
        "instructions": f"This is a work ticket of an orchestrator of coding agents. Does the ticket change the {a} part of the orchestrator? The {a} part: {desc(a)}"}
     for a in proj}
Q["which"] = {"type": "choice", "instructions": "Which protected part of the orchestrator does this work ticket change?",
              "criteria": {**{a: proj[a]["description"] for a in proj}, "none": "The ticket changes no protected part."}}
for c in cases:
    if c["issue"] == 709: continue
    body = {"state": (c["title"] + "\n" + c["text"])[:cut], "questions": Q}
    t0 = time.time()
    try:
        d = json.load(urllib.request.urlopen(urllib.request.Request(url + "/v1/systemone", json.dumps(body).encode(),
                      {"Content-Type": "application/json"}), timeout=900))
        ans = d["answers"]
        p = {a: round(ans[f"area_{a}"]["noul"], 3) for a in proj}
        which = {k: round(v, 3) for k, v in ans["which"]["probabilities"].items()}
        err = None
    except Exception as e:
        p, which, err = {}, {}, str(e)[:200]
    print(json.dumps({"issue": c["issue"], "expected": c["expected"], "p": p, "which": which,
                      "secs": round(time.time() - t0, 1), "err": err}), flush=True)
