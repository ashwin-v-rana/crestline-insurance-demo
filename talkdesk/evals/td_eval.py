#!/usr/bin/env python3
"""Talkdesk Agent Evaluation helper for the Crestline agent system.

  python3 -I td_eval.py build                 # crestline_scenarios.json -> build/dataset.json
  python3 -I td_eval.py push                  # create or replace the platform dataset
  python3 -I td_eval.py run <version> <name> [runs] [--system <id>] [--tags a,b]
  python3 -I td_eval.py report <job> [<job> ...]   # per-scenario score + latency, side by side
  python3 -I td_eval.py fails <job>           # every failed goal with the judge's reason

Auth: the Talkdesk token in ../tests/.tok (run ../tests/get_token.sh first).
Build reads the test customer's name, email and phone from Supabase with the
service-role key in ../../../Crestline_partner_core/.env.local, so they never
enter git; build/ is gitignored.
"""
import json, os, subprocess, sys, tempfile, uuid, statistics

HERE = os.path.dirname(os.path.abspath(__file__))
API = "https://api.talkdeskapp.com"
GOLDEN = "0f59d764-bbcd-4d4c-beec-61a0171f2882"
SRC = os.path.join(HERE, "crestline_scenarios.json")
BUILD = os.path.join(HERE, "build", "dataset.json")
BINDING = os.path.join(HERE, "dataset_binding.json")   # dataset id, no personal data
CORE_ENV = os.path.join(HERE, "..", "..", "..", "Crestline_partner_core", ".env.local")


def token():
    return open(os.path.join(HERE, "..", "tests", ".tok")).read().strip()


def curl(method, url, headers, data=None):
    """HTTP via curl (it uses the macOS trust store; Homebrew Python has none).
    Headers go in on stdin so tokens never show in the process list."""
    cfg = "".join(f'header = "{k}: {v}"\n' for k, v in headers.items())
    with tempfile.NamedTemporaryFile(delete=False) as f:
        f.write(data or b"")
        body = f.name
    try:
        args = ["curl", "-sS", "-X", method, "-K", "-", "-w", "\n%{http_code}", url]
        if data is not None:
            args += ["--data-binary", "@" + body]
        out = subprocess.run(args, input=cfg.encode(), capture_output=True, timeout=180)
    finally:
        os.unlink(body)
    if out.returncode:
        sys.exit(f"curl {method} {url}: {out.stderr.decode()}")
    text, _, code = out.stdout.decode().rpartition("\n")
    return int(code), text


def req(method, path, body=None, headers=None, raw=False):
    h = {"Authorization": f"Bearer {token()}", "Accept": "application/json"}
    h.update(headers or {})
    data = body
    if isinstance(body, (dict, list)):
        data = json.dumps(body).encode()
        h["Content-Type"] = "application/json"
    code, text = curl(method, API + path, h, data)
    if code >= 400:
        sys.exit(f"{method} {path} -> {code}: {text[:800]}")
    return text if raw else (json.loads(text) if text.strip() else None)


def read_env(path):
    env = {}
    for line in open(path):
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            env[k] = v.strip().strip('"').strip("'")
    return env


def test_customer(cid):
    env = read_env(CORE_ENV)
    url = env.get("SUPABASE_URL") or env["NEXT_PUBLIC_SUPABASE_URL"]
    key = env["SUPABASE_SERVICE_ROLE_KEY"]
    code, text = curl("GET", f"{url}/rest/v1/customers?cid=eq.{cid}&select=first_name,last_name,email,phone",
                      {"apikey": key, "Authorization": f"Bearer {key}"})
    rows = json.loads(text) if code == 200 else []
    if not rows:
        sys.exit(f"test customer {cid} not found")
    return rows[0]


def build():
    src = json.load(open(SRC))
    cid = src["test_customer"]["customer_id"]
    c = test_customer(cid)
    app_input = json.dumps({"ai_agent_skill_variables": {
        "authenticated": "true", "customer_id": cid,
        "customer_fname": c["first_name"], "customer_lname": c["last_name"],
        "customer_email": c["email"], "phone_number": c["phone"]}})
    macros = {"@closing": src["closing_goal"], "@no_sorry": src["no_sorry_goal"]}
    rows = []
    for s in src["scenarios"]:
        steps = "\n".join(f"{i}. {m}" for i, m in enumerate(s["messages"], 1))
        lines = ["Send these messages in this order, one per turn, waiting for the agent's reply each time:", steps,
                 src["signed_in_rule"] if s["signed_in"] else src["not_signed_in_rule"],
                 *s.get("rules", []), *src["common_rules"]]
        row = {
            "scenario_id": s["id"],
            "turn_type": "DYNAMIC_MULTI_TURN",
            "simulator_scenario_description": s["name"],
            "simulator_persona": s["persona"],
            "simulator_instructions": "\n".join(lines),
            "simulator_goals": s["goal"],
            "simulation_max_turns": s.get("max_turns", 12),
            "reference_goals": [macros.get(g, g) for g in s["goals"]],
            "tags": ["crestline"] + ["cr_" + t for t in s.get("tags", [])],
        }
        if s["signed_in"]:
            row["application_input"] = app_input
        assert len(row["simulator_instructions"]) <= 3000, s["id"]
        rows.append(row)
    os.makedirs(os.path.dirname(BUILD), exist_ok=True)
    old = os.umask(0o077)
    json.dump(rows, open(BUILD, "w"), indent=1)
    os.umask(old)
    print(f"built {len(rows)} rows -> {BUILD}")
    return src, rows


def multipart(fields, filename, payload):
    b = uuid.uuid4().hex
    parts = []
    for k, v in fields.items():
        parts.append(f'--{b}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode())
    parts.append(f'--{b}\r\nContent-Disposition: form-data; name="file"; filename="{filename}"\r\n'
                 f'Content-Type: application/json\r\n\r\n'.encode() + payload + b"\r\n")
    parts.append(f"--{b}--\r\n".encode())
    return b"".join(parts), {"Content-Type": f"multipart/form-data; boundary={b}"}


def push():
    src, rows = build()
    # Tags must be in the account registry before rows can be filtered by them.
    reg = req("GET", "/ai-platform/scenario-tags")
    have = {t["name"] for t in reg["tags"]}
    want = sorted({t for r in rows for t in r["tags"]} - have)
    if want:
        req("PUT", "/ai-platform/scenario-tags", {"names": sorted(have | set(want)), "etag": reg["etag"]})
        print("registered tags:", ", ".join(want))
    name = src["dataset_name"]
    body, h = multipart({"name": name, "description": src["description"]}, "dataset.json", json.dumps(rows).encode())
    existing = [d for d in req("GET", "/multi-agent/evaluation/datasets") if d["name"] == name]
    if existing:
        did = existing[0]["id"]
        req("PUT", f"/multi-agent/evaluation/update-dataset/{did}", body, headers=h, raw=True)
        print(f"replaced dataset {name} ({did}), {len(rows)} rows")
    else:
        did = req("POST", "/multi-agent/evaluation/upload-dataset", body, headers=h)["dataset_id"]
        print(f"created dataset {name} ({did}), {len(rows)} rows")
    json.dump({"dataset_id": did, "name": name}, open(BINDING, "w"), indent=1)


def run(args):
    system = GOLDEN
    tags = None
    if "--system" in args:
        i = args.index("--system"); system = args[i + 1]; del args[i:i + 2]
    if "--tags" in args:
        i = args.index("--tags"); tags = [t if t == "crestline" or t.startswith("cr_") else "cr_" + t for t in args[i + 1].split(",")]; del args[i:i + 2]
    version, name = int(args[0]), args[1]
    runs = int(args[2]) if len(args) > 2 else 3
    did = json.load(open(BINDING))["dataset_id"]
    payload = {"name": name[:50], "agent": {"id": system, "version": version},
               "dataset": {"id": did, **({"tags": tags} if tags else {})},
               "evaluation": {"metrics": ["AgentGoalAccuracy"], "turn_type": "dynamic_multi_turn", "runs": runs}}
    job = req("POST", "/ai-platform/agent-evaluation/jobs", payload)
    print(f"job {job['id']} scheduled: {name} on {system} v{version}, {runs} run(s)")


def job(jid):
    return req("GET", f"/ai-platform/agent-evaluation/jobs/{jid}")


def report(jids):
    jobs = [job(j) for j in jids]
    per = []
    for j in jobs:
        sc = (j.get("details") or {}).get("results", {}).get("scenarios", [])
        agg = {}
        for s in sc:
            a = agg.setdefault(s["name"], {"scores": [], "lat": []})
            a["scores"] += [m["score"] for m in s.get("metric_scores", []) if m["metric_name"] == "agent_goal_accuracy"]
            a["lat"] += s.get("response_times_ms") or []
        per.append(agg)
    for j in jobs:
        c = j["config"]
        print(f"# {j['name']} | {j['status']} | v{c['agent']['version']} | runs {c['evaluation']['runs']} | "
              f"aggregate {j.get('summary', {}).get('aggregate_score')}")
    names = sorted({n for a in per for n in a})
    hdr = "scenario".ljust(58) + "".join(f"| job{i + 1} score  p50ms  p90ms " for i in range(len(jobs)))
    print(hdr)
    for n in names:
        line = n[:57].ljust(58)
        for a in per:
            x = a.get(n)
            if not x or not x["scores"]:
                line += "|      -      -      - "; continue
            lat = sorted(x["lat"]) or [0]
            p90 = lat[min(len(lat) - 1, int(0.9 * len(lat)))]
            line += f"| {statistics.mean(x['scores']):9.1f} {statistics.median(lat):6.0f} {p90:6.0f} "
        print(line)
    for i, a in enumerate(per):
        lat = sorted(l for x in a.values() for l in x["lat"])
        if lat:
            print(f"job{i + 1}: all turns p50 {statistics.median(lat):.0f} ms, p90 {lat[int(0.9 * len(lat))]:.0f} ms, n={len(lat)}")


def fails(jid):
    j = job(jid)
    for s in j["details"]["results"]["scenarios"]:
        e = req("GET", f"/ai-platform/agent-evaluation/jobs/{jid}/artifacts?key={s['evaluation']}")
        for m in e.get("metric_scores", []):
            try:
                r = json.loads(m.get("reasoning") or "{}")
            except json.JSONDecodeError:
                continue
            for g in r.get("goals", []):
                if g.get("result") != "passed":
                    print(f"[{s['name'][:3]} run {s.get('run', 1)}] FAIL {g['id']}: {g['goal'][:110]}\n    -> {g.get('reasoning', '')[:400]}")


if __name__ == "__main__":
    cmd, rest = (sys.argv[1], sys.argv[2:]) if len(sys.argv) > 1 else ("", [])
    {"build": lambda: build(), "push": push, "run": lambda: run(rest),
     "report": lambda: report(rest), "fails": lambda: fails(rest[0])}.get(cmd, lambda: sys.exit(__doc__))()
