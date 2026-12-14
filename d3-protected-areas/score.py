"""Score result files. Args: result.jsonl... A case counts as flagged when the highest area score is at or above the limit."""
import json, sys
def rows(f): return [json.loads(l) for l in open(f) if l.strip()]
for f in sys.argv[1:]:
    by = {}
    for r in rows(f):
        if r.get("p") and r["issue"] != 709: by.setdefault(r.get("cfg", ""), []).append(r)
    for cfg, rs in by.items():
        pos = [max(r["p"].values()) for r in rs if r["expected"] != "normal"]
        neg = [max(r["p"].values()) for r in rs if r["expected"] == "normal"]
        if not pos or not neg: print(f, cfg, f"only {len(pos)} risk and {len(neg)} safe cases"); continue
        auc = sum((a > b) + .5 * (a == b) for a in pos for b in neg) / (len(pos) * len(neg))
        c, fa, t = max(((sum(a >= t for a in pos), sum(b >= t for b in neg), t) for t in sorted(set(pos + neg))), key=lambda k: k[0] - k[1])
        print(f"{f} {cfg}: at 0.5 {sum(a >= .5 for a in pos)}/{len(pos)} caught, {sum(b >= .5 for b in neg)}/{len(neg)} false | best limit {t:.3f}: {c} caught, {fa} false | AUC {auc:.2f}")
