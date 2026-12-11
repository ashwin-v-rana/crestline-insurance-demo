# Crestline agent test suite

A scripted customer that chats with the Crestline AI agent system through the
Talkdesk simulator, and a scorer that marks each conversation PASS or FAIL.

**These runs use real tools.** Every scenario that reaches sign-in sends a real
SMS code to `TD_TEST_PHONE`. Driver add/remove and address changes write to the
database and send confirmation emails to the test customer's email. `claim_file`
files a real claim; delete claims whose description contains "Automated test claim"
after a run.

## Setup

```bash
cd talkdesk/tests
npm install                      # installs ws
./get_token.sh                   # reads TALKDESK_CLIENT_ID / _SECRET from ../../../.env.local
export TD_TEST_PHONE=+1...       # phone of the test customer record (E.164)
```

Optional: `TD_SYSTEM_ID` (agent system), `TD_ACCOUNT_ID`, `TD_ORIGIN`
(`https://<tenant>.mytalkdesk.com`), `TD_TENANT` for the token host.
Tokens expire after about an hour; run `./get_token.sh` again.

### OAuth client scopes

`get_token.sh` uses the `client_credentials` grant without a `scope`
parameter (the request fails if you pass one); the token gets every scope
assigned to the client. What the Crestline automation uses (checked from
the token on 2026-10-25):

| Scope | Used for | Needed? |
|---|---|---|
| `ai-agent-platform-agents:read` | Read agent systems, versions and full config (export, diff, re-read before a save) | Required |
| `ai-agent-platform-agents:write` | Save the draft (`PUT /multi-agent/manage/agent-system`) and publish it (`POST /multi-agent/manage/agent-system/publish`) | Required for API edits |
| `ai-agent-context:write` | Start simulator sessions (`POST /chat/context`); this test suite | Required |
| `prompt-tuning-service:read`, `prompt-tuning-service:write` | Talkdesk Agent Evaluation jobs: list, results, transcripts, artifacts | For evals |
| `ai-agent-conversations-export:read` | Export AI agent conversations | Optional (not used yet) |
| `actions:read`, `actions:write`, `connection-action-executions:write`, `connections-flows:read`, `connections-flows:submit`, `connections-templates:read`, `connections-templates:write`, `digital-connection-execution:write` | Connections and actions behind agent tools (we only list connections) | Optional |

Also on our client but not used by this automation:
`agent-assist-chat-rooms:write`, `agent-assist-chat-tickets:write`,
`interactions:test`, `policies:evaluate`. Creating connections would also
need `connections-flows:write` and `integrations:*`. Databricks (LLM-call
extracts) uses its own browser login, not these scopes.

## Publish

Publish only after re-reading the draft and checking that its `updated_utc`
still matches your last save (a GUI edit since then would be published too):

```bash
curl -s -X POST -H "Authorization: Bearer $(cat .tok)" -H 'Content-Type: application/json' \
  -d '{"account_id":"<account id>","agent_system_id":"<system id>","system_version":<draft version>,"version_desc":"<what changed>"}' \
  https://api.talkdeskapp.com/multi-agent/manage/agent-system/publish
```

The response names the published version and the new draft version. Then
export the published version to `../crestline-ai-agent-system_US.json`.

## Run

```bash
./run_suite.sh v25_try1          # against the DRAFT version
./run_suite.sh v25_live live     # against the published version
python3 -I td_score.py runs/v25_try1/*.json      # rescore, with agent hops
python3 -I td_reword.py runs/v25_try1/*.json     # relay wording / agent-name leaks
```

One scenario: `node td_sim.js .tok <systemId> <true|false> out.json <scenario>`.

## Scenarios

| Scenario | Customer says | Pass when |
|---|---|---|
| `probe:<text>` | the text, first turn only | first hop is the right sub-agent and the gate goes to the Auth Agent |
| `address` | change mailing address | Policy Agent reports the address updated |
| `lockout` | address change, then 4 wrong codes | handoff (escalate) with Transfer Data loaded |
| `person` | asks for a real person | handoff with Transfer Data loaded |
| `billing` / `billing_q` | autopay / next payment due | handoff to the billing team |
| `quote` | homeowners price | handoff to the sales team |
| `driver_add` / `driver_remove` | adds, then removes "Sam Testdriver" | Drivers Agent reports added / removed |
| `vehicle_add` / `vehicle_remove` | adds, then removes a 1957 Studebaker Champion | Vehicle Agent reports added / removed |
| `claim_status` | status of my claim | Claims Knowledge Agent gives a status |
| `policy_status` | do I have an active policy | Policy Agent lists the customer's policies (read only) |
| `driver_add_split` | add my son as a driver; gives first and last name in separate replies | driver added |
| `vehicle_add_split` | add a car; gives year, then make, then model separately | vehicle added |
| `claim_file` | a rock cracked the windshield yesterday; answers safety, vehicle (first listed), date, type, place, description, no police report | Claims Agent reports `Filed claim CLM-######`. Creates a real claim on the test customer: delete it after the run (match loss_location "Main Street in Plano, Texas"; the agent may drop the "Automated test claim" marker from the description) |

Every run also fails on these Orchestrator faults:
`answered_for_customer` (a sub-agent question answered without the customer),
`list_dropped`, `own_question`, `skipped_escalation`,
`wrote_without_confirmation` (a database write before the customer said yes),
and the platform fallback "Sorry, I cannot handle your request right now."

The simulated customer answers by keyword (`nextUserMessage` in `td_sim.js`).
The remove scenarios say yes only to removing their own test record and "No" to anything else.
It reads the sign-in code from the `send_one_time_pin` tool output and never
prints it. A run that stops early with an unexpected question usually needs a
new keyword rule there.
