# Decision proposal D10: optional online AI Tutor

> **Status: proposal for the project owner. Not approved for use with
> learners.** Owner decision 2026-12-05 (MASTER_ROADMAP.md, D10): keep the
> backend code, switched off. Nothing here is in the app. The privacy notice
> is not changed to allow online AI until this is approved and the owner or
> the institution's Data Protection Officer agrees the wording.
> Numbered D10 because D8 (progress reporting) and D9 (order) are taken.

## 1. What is being decided

Whether learners may choose an **online** AI Tutor, answered by an outside
AI provider through an OmniRoute gateway on the classroom computer, next to
the existing **local** Tutor (Ollama `qwen2.5:3b` on the classroom computer).

What already exists (backend only, off by default, committed locally on
`feat/hybrid-tutor` in `090e2b7`, not pushed):
`backend/learnlite_api/online_provider.py`, the `provider` field on
`/ai/chat` and `/ai/chat/stream`, and settings `LEARNLITE_ONLINE_AI=false`,
`LEARNLITE_ONLINE_FALLBACK=none`. The app cannot select online AI yet.

## 2. Proposed decision (summary)

| # | Topic | Proposal |
|---|---|---|
| a | Default | Local Tutor stays the default and the only Tutor that works without the Internet. Online AI is off on the server until the owner turns it on. |
| b | Who switches it on | Two keys: the owner turns it on for the classroom computer (`LEARNLITE_ONLINE_AI=true`), **and** each learner opts in inside the app. |
| c | Consent | Opt-in only, never pre-selected. For learners under 18, a parent or guardian agrees first through the school (see §4). Turning it off is one tap and takes effect on the next question. |
| d | Provider | **One** named paid API provider, chosen by the owner, with a written policy of no training on API data and short or zero retention. No free tiers, consumer-account logins or cookie-based providers (see §3). |
| e | Data sent | Only what the Tutor already uses (see §5). No name, email, Firebase UID or token is sent to the gateway or provider. |
| f | Retention | LearnLite keeps nothing. OmniRoute request logging is turned off or minimised. The provider's retention is stated in the notice. |
| g | Failure | No silent switching. If online AI fails, the learner sees a clear message and can switch to the local Tutor. `LEARNLITE_ONLINE_FALLBACK` stays `none`. |
| h | Offline learning | Unchanged: lessons, vocabulary, dictionary, quizzes and progress never need online AI. |

## 3. Online provider selection

OmniRoute can route to hundreds of providers, including "free" ones that
work by signing in with a personal consumer account, browser cookies, or
another tool's login. For a school app with minors these are not
acceptable: their terms usually forbid this use, their data policies are
consumer policies, and the account belongs to a person, not the school.

Proposed rules:
1. Exactly one provider and one pinned model at a time
   (`LEARNLITE_OMNIROUTE_MODEL`). No automatic routing across providers.
   Each new provider requires owner approval.
2. A paid API account owned by the school or project, not a person.
3. The provider must state in writing that API inputs are not used for
   training, and how long they are kept. Prefer a zero-data-retention
   option where the provider offers one.
4. The provider key lives only in OmniRoute on the classroom computer.
   The app never has it; the LearnLite server has only the gateway's own key.
5. A spending cap set at the provider, because the LearnLite rate limits
   (12 questions a minute per learner) do not cap cost.

`[Owner: name the provider, model, its data-use and retention terms, and
the monthly spending cap.]`

## 4. Learner consent and opt-in

- **Where:** a switch in the Tutor settings, "Online AI (uses the Internet)",
  off by default. It is shown only when the server reports
  `online_enabled: true` (already in `/ai/status`).
- **What the learner sees before switching on:** a short screen saying the
  question goes to `[provider]` over the Internet, what is sent, how long
  `[provider]` keeps it, and that answers may be wrong. Buttons: "Turn on"
  and "Not now".
- **Minors:** the Data Privacy Act's consent must be freely given, specific
  and informed; a child may not be able to give it alone. Proposal: the
  school collects guardian consent on paper or its own form, and the
  teacher tells learners whether they may switch it on. The app does not
  collect guardian details. `[Owner/DPO: confirm the age and the process.]`
- **Where the choice is stored:** on the phone, per signed-in account, in
  the existing app settings. Guests cannot use online AI (they cannot use
  the Tutor at all today).
- **Each reply** shows which Tutor answered ("Online AI" or "Classroom
  computer"), from the `provider` field the server already returns.
- **Withdrawing:** switching it off stops sending from the next question.
  Earlier questions already sent are covered by the provider's retention.

## 5. Data sent to the third-party provider

Per question, from the LearnLite server through OmniRoute to the provider:

| Sent | Notes |
|---|---|
| The Tutor's system instructions | Fixed text, no learner data. |
| The learner's latest question | Free text. Learners may type personal details; the consent screen warns them not to. |
| Earlier messages of this conversation | Trimmed to about 6,000 characters (`LEARNLITE_TUTOR_HISTORY_CHARS`). |
| Matching workbook entries and lesson passages | LearnLite's own Subanen material, labelled "pending review". The owner should confirm the community agrees to these being sent to an outside company. |
| A random request ID | For matching log lines; not linked to the learner outside LearnLite. |

**Not sent:** the learner's name, email, Firebase UID, ID token, progress,
quiz results, avatar, or device details. The provider sees the classroom
computer's Internet address, not the phone's.

**Subanen material:** sending workbook words and lesson text to an outside
provider is a cultural-data question as well as a privacy one.
`[Owner: confirm with the Subanen language partners.]`

## 6. Conversation privacy and retention

| Place | What is kept | How long |
|---|---|---|
| Phone | The saved Tutor conversation (existing feature) | Until the learner deletes it or the app |
| LearnLite server | Nothing; the question is in memory only while answering. Log lines record status codes, never question text or keys. | Not stored |
| OmniRoute (classroom computer) | By default (v3.8.54, checked 2026-12-05): one JSON file per request in `DATA_DIR/call_logs/` with the **full request** (system rules, conversation, question) and the **full reply**. `ENABLE_REQUEST_LOGS=false` does **not** stop this. Setting `noLog: true` on LearnLite's gateway key does: tested, no question text in `call_logs/` or SQLite afterwards. Metadata (time, model, token counts) is still kept. | Bodies: none with `noLog`. Metadata: 7 days (`CALL_LOG_RETENTION_DAYS`) |
| Online provider | Per its API terms | `[Owner: from §3]` |

## 7. Local Ollama compared with online AI

| | Local (Ollama `qwen2.5:3b`) | Online (via OmniRoute) |
|---|---|---|
| Needs the Internet | No | Yes, on the classroom computer |
| Where the question goes | Classroom computer only | Classroom computer, then `[provider]` |
| Cost | None | Per question, paid by `[owner]` |
| Answer quality | Small model; slow on this PC | Usually better; depends on model |
| Subanen accuracy | Guarded by the same rules | Same guard runs on the reply; a larger model may still invent Subanen words, and the guard catches only the listed forms |
| Extra load on the PC | Model in memory (about 2-3 GB) | OmniRoute service (see the measurement report) |
| Default | Yes | No, opt-in |

## 8. Error handling and availability

Already implemented and tested (backend):
- Online AI off on the server: the request is refused with "Online AI is
  turned off on the classroom computer. Use the local Tutor." It is never
  answered locally in its place.
- Gateway stopped, no Internet, bad key, provider limit reached or timeout:
  one clear message each, ending in "use the local Tutor". No internal
  address, port or key is shown.
- `LEARNLITE_ONLINE_FALLBACK=none` (proposed to stay): no automatic switch to
  the local model. `ollama` would answer locally and mark the reply
  `"fallback": true`; not proposed, because it changes where the data goes
  without the learner choosing.
- Sign-in, verified email, revoked-token checks, rate limits and duplicate
  protection apply to both Tutors.

App work (after approval): show the message with a "Use local Tutor" button
that switches only when the learner taps it.

## 9. Proposed privacy notice wording

To replace the "AI Tutor (optional)" paragraph, after approval:

> **AI Tutor (optional).** If your class uses the AI Tutor, your question,
> the earlier messages of the same conversation, and the LearnLite words and
> lesson text that match it are sent to your classroom's computer, with your
> sign-in so the computer knows you are a LearnLite learner.
>
> *Classroom Tutor (default).* The answer is written on the classroom
> computer. Your question does not go to the Internet.
>
> *Online AI (only if you switch it on).* Your question, the earlier
> messages of the conversation and the matching LearnLite words and lesson
> text are sent over the Internet to `[provider]`, a company that writes the
> answer. Your name, email address and sign-in are **not** sent to
> `[provider]`. `[Provider]` keeps this information for `[period]` and
> `[does / does not]` use it to train its AI `[link to its terms]`. Do not
> type your full name, address, phone number or other private details into
> the Tutor. You can switch Online AI off at any time in Tutor settings.
> `[If under 18: your parent or guardian must agree first, through your
> school.]`
>
> Answers from either Tutor can be wrong. Subanen words that are not yet
> checked by a fluent speaker are marked "pending review".

Rows to add to the reviewer table: "Online AI question, history and
matching workbook entries | Not stored by LearnLite | Classroom server, then
OmniRoute, then `[provider]` | `online_provider.py`, `main.py`".

Data Privacy Act review items this adds: the provider as a service provider
(Sec. 14), cross-border transfer, the consent process for minors, and the
retention entries above.

## 10. Questions for the owner

1. Which provider and model, with what data-use terms and spending cap?
2. Minimum age and guardian-consent process for online AI?
3. Do the Subanen language partners agree to workbook and lesson text being
   sent to an outside provider?
4. Should online AI be limited to certain accounts (for example teachers
   first), which would need a server-side allowlist?
5. Keep `LEARNLITE_ONLINE_FALLBACK=none`? (Proposed: yes.)
