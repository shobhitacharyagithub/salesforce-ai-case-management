# AI Case Management for Lending Servicers (Salesforce + Claude)

**Every customer email or call is triaged in seconds: category, priority, sentiment, escalation risk and regulatory
flags, each backed by the customer's own words, and an agent stays in control of every decision.**

## The industry problem

Consumer lending servicers (auto, personal and mortgage loans) handle a constant stream of emails and calls. Hidden
in them are cases that carry regulatory weight: complaints with acknowledgement and response deadlines, hardship and
bereavement, suspected fraud, vulnerable customers, SMS opt-outs. Agents triage by hand, so a complaint read as
"billing question" misses its deadline and a fraud report waits in a general queue. Servicers need fast, consistent
triage they can audit, not a black box.

## What it does

1. **Intake:** cases arrive by email (email service) or logged calls, matched to the customer's contact.
2. **Claude triage:** category and subcategory, priority, sentiment, escalation risk (0–100), customer asks, account
   reference and six flags (complaint, hardship, bereavement, fraud, vulnerable, SMS opt-out), each with the **exact
   quote** from the customer that supports it.
3. **Rules route the case:** fraud to the fraud queue, hardship and bereavement to the hardship team, complaints and
   high-risk cases to complaints; priority is raised for fraud, bereavement or high risk. SLAs come from the category.
4. **Compliance side effects:** a complaint creates a register entry with 5- and 15-business-day deadlines; an opt-out
   updates the contact (backed by a keyword check in case the model misses it).
5. **Agent in control:** every AI value is logged as a decision the agent accepts, overrides (with a reason) or replaces,
   so accuracy is measured per item.
6. **Helpers:** duplicate detection (no AI, scored on customer signals), Prompt Builder case summaries and suggested
   replies, and a closure check before resolving (missing root cause, complaint without a final response, opt-out not
   applied, unconfirmed duplicate).
7. **Reporting:** open cases by category, SLA breaches, flagged cases, reopened cases, AI accuracy by item, AI cost by
   month and the complaints register.

Tested on 19 fictional cases, it got the category right on 19/19 and found 17/17 flags, and a prompt-injection case
stayed contained, at about 1 cent per case.

## Screenshot

A complaint case in the service console: the AI triage panel with the complaint flag and the customer's quote,
category, priority, sentiment and escalation risk, next to the agent's actions:

![AI triage panel on a complaint case](docs/screenshots/ai-triage.jpg)

## Built with

Apex (email handler, queueable Claude triage, rules engine, duplicate finder, closure check, scheduler), Prompt Builder
templates through the Einstein Trust Layer, Lightning Web Components (triage panel, case actions), custom metadata
for categories and settings, queues, reports and a dashboard. Test cases with expected answers are in
`scripts/test_cases.json`.

## Run it

```bash
sf org login web -a refi-dev
./scripts/deploy.sh
```

Before deploying:
- The generators read your username from the org (or set `CMS_RUN_AS`). This repo has placeholders in the generated
  queue, email-service and dashboard files.
- Create a `Claude` Named Credential with your API key.

## How this was built

I designed the architecture, data model, guardrails and evaluation, and built it with
Claude Code as my pair programmer. Key design decisions:
- Every AI value carries the customer's own quote, and the agent accepts, overrides (with a reason) or replaces it, so accuracy is measured per item.
- Routing and priority come from rules, not the model: the AI classifies, the rules decide where the case goes.
- Compliance side effects (complaint deadlines, SMS opt-outs) are backed by a keyword check in case the model misses them.

## License

MIT. All test cases and customers are fictional.
