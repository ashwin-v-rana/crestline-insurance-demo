# Crestline Agent Evaluation dataset

Talkdesk Agent Evaluation (AI Agent Platform -> Agent Evaluation) dataset for the
Crestline GOLDEN agent system, built for the GPT-4.1-mini (`model-2026`) ->
GPT-5.6-luna (`model-2027-1`) model migration.

| File | What it is |
|---|---|
| `crestline_scenarios.json` | Source of truth: 24 scenarios (simulated customer script + gold goals). Edit this. |
| `td_eval.py` | Builds the platform rows, pushes the dataset, schedules jobs, compares results. |
| `dataset_binding.json` | The platform dataset id the push created (no personal data). |
| `build/` | Generated rows with the test customer's details filled in. Gitignored. |

## How the scenarios work

- **Signed in** scenarios pass `application_input` =
  `{"ai_agent_skill_variables": {"authenticated": "true", "customer_id": ..., "customer_email": ...}}`,
  so the auth gate is already open and no OTP is needed. They run as the test
  customer (Jennifer Martinez); `build` reads her name, email and phone from
  Supabase so they never enter git.
- **Not signed in** scenarios (C02, C03, C11, C12, C20) never complete sign-in, so
  no SMS code is sent.
- Every goal is judged by Agent Goal Accuracy (LLM judge, all CRITICAL).
- Tags in the account registry: `crestline` plus `cr_<area>` (max 15 chars).
  Run a subset with `--tags write,consent`.

**Real side effects.** C15/C16/C17 add a driver (Sam Testdriver), a vehicle
(1957 Studebaker Champion) and a glass claim ("Automated test claim", Main Street
in Plano) to the test customer on every run; C01/C15/C16/C17/C19 send confirmation
emails to the test customer's email. Clean up after a run (soft-remove the test
driver/vehicle, delete the test claims).

## Use

```bash
cd talkdesk/tests && ./get_token.sh && cd ../evals
python3 -I td_eval.py push                    # create or replace the dataset
python3 -I td_eval.py report <job> [<job>]    # score + p50/p90 latency per scenario, jobs side by side
python3 -I td_eval.py fails <job>             # every failed goal with the judge's reasoning
```

Scheduling a job (`td_eval.py run`) needs a **user** token: the OAuth app client
gets 401 on `POST /ai-platform/agent-evaluation/jobs`. Start jobs in the UI
instead: Agent Evaluation -> Create Evaluation -> dataset
`Crestline_Golden_Migration_2026-12`, the agent system and version, metric Agent
Goal Accuracy, 3 runs.

## Model migration checklist

1. Baseline: run the dataset (3 runs) on the live version, still on GPT-4.1-mini.
2. Duplicate the orchestration, enable all feature flags, set Orchestration
   settings -> AI Model Settings to GPT-5.6-luna, save.
3. Run the same dataset (3 runs) on the duplicate.
4. `td_eval.py report <baseline job> <luna job>` compares score and latency per
   scenario; `fails` shows why goals failed. Voice experience is not covered
   by these text evals: check it in a voice test call.
5. Fix prompt regressions, re-run, then switch the model on GOLDEN and publish.
