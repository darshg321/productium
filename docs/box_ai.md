# The Box, the insight pass and AI routing

Language in, ops out; all scheduling stays deterministic code.

## v2.0: three lanes (plan_v2.0.md §5.5)

- On the phone, no model (`local_command.swift`): start / switch / stop, "8:57-9:30 asic", "asic 10 min ago", "past 30
  min shower", "done X", "mood 4". Only when the name is exactly one existing tile (name or alias) or one open task;
  it never creates anything and never acts on a typo. `Conversation.addLocal` records it outside the model's
  history; the receipt has Undo.
- Sonnet, low: plain Box turns. The reply is streamed (`AIRequest.stream`, `MessageStream`; the prompt asks for
  `reply` first) and the message is echoed at once.
- Opus, medium (`BoxRouting`): screenshots, timetables and long messages; one retry when Sonnet's ops all failed or
  couldn't be read (`shouldEscalate`); task intake with its split (`task_split.swift`); the weekly review.
- Context (`BoxContext`): each series is sent once (a day lists a repeating entry only when it differs), planned
  routines only through tomorrow, plus the plan as budgets and queues, what's short, today's mood, why Next is
  next, the track record and About You. A conversation whose cache has expired is archived, not replayed
  (`Conversation.startFreshIfCold`). Insight, refine and taxonomy passes wait while the Box is busy.
- The weekly pass (`InsightPass`) writes no note: at most three findings, each with evidence and one change applied
  only on Apply (`ReviewFindings.apply`, listed in What Productium Thinks), and the About You lines, applied at once.
- A name that only looks like an open task is asked about ("Count toward …?", `task_link.swift`), never linked.

## 4. The box

`Box.swift` (prompt, context, schema), `BoxOps.swift` (`BoxOp`, `BoxApplier`, risk) with one `box_ops_*.swift` file per
noun, `BoxSideOps.swift` (settings, screens), `refs.swift` (`Ref`); App `box_actions.swift`. Replies are read by
`AIResponse` (`ai_response.swift`): the tool's input, else JSON repaired from the text (`StructuredRepair`,
`LooseJSON`); `ModelText` cleans text the user sees.

- Files (v2.1 §13 Q4: there's no school account or LMS link): the Inbox's file button takes a PDF, image or text
  file. PDF pages go as images (`DumpBox.pdfPages` at most, so tables keep their layout), text goes into the box. A
  school calendar or syllabus becomes `term add` per term (seasons) and `task add` per assignment.
- `AppModel.submit` saves each message (including screenshots) to the outbox before sending it to Claude. Offline
  messages can be retried from the Inbox and retry on launch and refresh; duplicate failed sends reuse the item.
  Subscription limits defer sending until reset. Start buttons still work offline. `BoxReceipt.honest` reports failed
  and partial changes. A correction can set `revise_previous`: undo the preceding turn, then apply the replacement ops.
- Sonnet: `BoxPrompt.system()` (fixed so the server's cache holds; `BoxTests` caps its size), `BoxContext.make` (Settings, About Me, the
  running entry, the series, yesterday … +7 days with refs and flags, open tasks, track record, goals, places, rules,
  the category tree and recent days with untracked minutes), forced tool `BoxSchema.result` (`ops`, `reply`, `gap`, `queries`, `facts`), lenient
  `BoxResult.read` (a reply with no tool call is only accepted as a question; otherwise it's retried). Later turns
  send a context delta (`ConversationPolicy`).
- Ops include `quick_start.add`, `category.move` (also files same-title logs), `schedule.tidy`, and subtasks on
  `task.add` / `task.change`. The box can change `assumeRoutines` or `planSleep` after approval. Cancelling a task
  session in its first minute leaves the task open. Refs `e…`, `e…@day`, `t…`, `u…`, `g…`, `p…`, category ids. Editing a planned block
  makes it yours; one in the future is still a planned session (`DayEntry.isPlannedSession`) until it's tracked.
  `entry.start` named like an open task starts the task (`TaskMatch`: stems, typos); `task.add` that repeats an open
  task due the same day is added to it (`TaskMatch.twin`, "Added to Data Test"; not when under 2/3 of the words
  match and each title has a word the other lacks, "ASIC reel" ≠ "Film Icey reel"); task work is filed under Work ›
  Studying › subject (`CategoryTree.studyNode`); "dinner" is a setting (routines.dinnerTime). Manual task entry
  keeps an exact title/due-day check; inferred tasks use `TaskMatch.twin`. `BoxApplier.risk` holds (never refuses) removing a whole series, ≥1 h of your own logged time, or
  a new alarm: one Approve / Decline (`AppState.approvals`). Receipts are day by day; Undo restores the snapshot.
- Queries: `TimeQuery` run on the phone; `{q1.total}` etc. filled by code from `QueryResult` (raw minutes kept, so
  `avgPerDay` divides once); `ChartCard` draws one.
- `task.add` subtasks are steps (`WorkItem.step(of:…)`): each takes the parent's topics and Not Before and follows the
  one before it (`prerequisiteStep`). `task.remove` on a parent removes its steps too (`removeTask`; Undo brings them
  back). A date-only `due` is the end of that day (`Days.endOfDay`).
- Evals (`scripts/inbox-eval/run.sh`): `--v12` real prompts + everyday, A1–A3, nouns, warnings, K1
  actions and exceptions; filter `v177` for the new short messages and corrections. `--v12-reference` checks
  the reference ops offline; `--v12-nothing` checks that doing nothing fails. Also: `--v12q` 6 query cases; `--taxonomy`; `--insight`
  (fails on >3 changes, any refused, a 10+ word headline, or pattern numbers that aren't the code's). The four offline
  modes (`--v12-reference`, `--v12-nothing`, `--v12q-reference`, `--v12q-nothing`) run in CI's core-tests job.

## 5. Behaviour change (insight pass, applied quietly)

- `InsightPass.trigger` (`AppModel.insightPass(force:asked:)`): weekly with the review, or ≤1/day when a task is put
  off ≥3× or <50% of planned is done 3 days running, or when the student asks ("Why do I keep putting things
  off?"). One call (`AIFeature.review.route`: Opus, medium effort) returns the Weekly Note (the only visible output), changes, and about-me
  Inferred/Patterns lines. There is no approval step, no Today card and no toast.
- `ChangeLog` (`AppState.changes`): each change (knob, starter step, if-then intention, ≤1 belief group, about-me
  line) is applied at once and logged with reason, evidence, from → to and model. Settings → What Productium Thinks
  → Changes lists them with **Revert**, **Never Change This** (pin) and **Allow** (undo a pin). Safety is in code:
  Registry ranges and max steps, ≤1 change per target per 7 days, ≤3 per run, never sleep need/floor/trade-offs,
  never `(you)` lines or student-written data, no retry for 30 days after a revert; pins and reverts are per target
  (each belief group is its own).
- `Avoidance`: `WorkItem.deferralLog` events (snoozed, cantToday, skipped, neverStarted, dueMoved with the
  student's words); "Put off 3×" on rows and in the box context.
- `BehaviourPolicy` (Tier 2 values): maxBlockMinutes, capacityMultiplier, freeTimeMultiplier,
  followUpShiftMinutes, intentions.

## 9. AI routing, cost, server

- Server: claude-server on the Raspberry Pi (separate, general-purpose repo `../claude-server`), reached through the
  Productium server at `https://productium.darsh.app` (docs/server.md; `ClaudeClient.defaultURL`, `ProductiumServer`). It's the
  only address: Settings → Claude and onboarding ask only for the API key. Anthropic-compatible `/v1/messages` with images, `output_config.effort`,
  `cache_control ttl 1h`, `/v1/subscription`, `/v1/usage` (with the key's token limits, shown in Settings → AI Usage).
  `ClaudeClient` (App) sends, retries once (`AIRequest.retry`: a reply cut off at `max_tokens` retries with twice the
  limit), logs every call (`AICall`) to `AICallLog` (kept in full).
- The category tidy-up (`TaxonomyPass`): at most every 4 hours (foreground or background refresh) when 3+
  things you logged went into Other or new / thin leaves, else weekly; ops merge / rename / move / create and `file`
  (a title in Other → an existing node, its entries move and `CategoryRules` learns it). Splits only where you'd
  compare (study per subject); ways of getting somewhere are one Travel. At most `TaxonomyPass.maxOps` ops a run (the
  prompt says the same). Only the newest run can be reverted.
- `AIFeature.route(hackClub:)`: the box, project steps (breakdown, also the Whiteboard's) and the category tidy-up →
  Sonnet, low effort; the weekly note / insight pass (`review`) → Opus, medium; step refinement (`refine`, once per
  approved task) → Opus, medium on the server and Sonnet, medium on Hack Club AI. `max_tokens` is set per call: box
  3000 (`BoxTurn.request`), insight pass and refine 1500, Whiteboard steps 1600, tidy-up 1200, breakdown 700. These
  models always think, so both providers add room for it on top (claude-server `CLAUDE_SERVER_THINKING_HEADROOM`,
  Hack Club `HackClubAI.thinkingHeadroom`). Only output tokens count toward the daily budget (`UsageLedger`, default
  10k); over budget, background AI waits (the box always works). Screenshots ≤1280 px.
- Caching. Server: the first turn's context block carries `cache_control ttl 1h`; a live session
  (`ConversationPolicy.cacheTTL`) needs the history byte for byte, so screenshots stay in it until a gap that long,
  after which earlier ones are sent as "[image]" (`Conversation.messages(now:)`). Hack Club AI: 5-minute breakpoints
  (`HackClubAI.cache`) on the system prompt, the first turn's context block and the newest user message, so each box
  turn reads the last one's prefix; earlier screenshots are always "[image]". Cache reads and writes come back in
  `usage.prompt_tokens_details` and are priced as such.
- Hack Club AI: Settings → AI Usage → Provider picks the Productium server or Hack Club AI
  (`AIProvider`, standard defaults `ai.provider`; its key in the Keychain as `hackclub.key`, checked against
  `/proxy/v1/stats`). Requests are built as Anthropic Messages and translated by `HackClubAI.body` to
  `/proxy/v1/chat/completions` (system with `cache_control`, images as data URLs, tool use ↔ `tool_calls` / `tool`
  messages, schema → `response_format`, effort → `reasoning.effort`), and `HackClubAI.reply` turns the answer back
  into an Anthropic message, so history and the ledger are unchanged. Same model: the family alias maps to
  `anthropic/claude-sonnet-5.5` (opus / haiku / fable likewise). There the budget is dollars, not tokens: each record
  is priced from Hack Club's per-token prices (`HackClubAI.dollars`, records with an `anthropic/…` model), and once
  $1 is spent in a day everything waits (`AppModel.aiAllowed`, `ClaudeClient.overBudget` → `AIError.overBudget`; Hack
  Club's own cap is $3, 402). Backups, the leaderboard and server usage still use the Productium server
  (`serverConfigured`).
- DeepSeek (v2.1): the third choice under Provider (`AIProvider.deepseek`). claude-server serves Vercel AI Gateway's
  Token Pass models next to Claude, so it's the same `/v1/messages`, API key and streaming; `DeepSeekAI.request` sends
  every feature as `deepseek` with thinking on (`thinkingTokens` of room on top of max_tokens; thinking blocks are
  dropped by `AIResponse`) and adds `DeepSeekAI.boxNotes` to the box's prompt (Claude's prompt is untouched). Its
  constrained decoding writes only required keys, so tool and output schemas are rewritten: an all-optional object
  (`fields`, a query's `range` / `filter`) becomes a free object whose description lists its keys, and other optional
  keys become required and nullable; `AIResponse.candidates` drops the nulls.
- DeepSeek never fails the student on its own: a call that errors or can't be read goes once more to Claude on the same
  server (`ClaudeClient.complete(viaClaude:)`, `send`'s third try), and a box turn whose ops all failed is read again
  by Claude Opus (`BoxRouting.shouldEscalate`, `send(viaClaude:)`). Spend is counted in dollars at list prices
  (`DeepSeekAI.dollars`, about $0.001 a box turn, $0.003 for the weekly review); past `DeepSeekAI.dailyDollars` ($3)
  in a day, calls go to Claude under its token budget. claude-server enforces the same $3 per key per UTC day
  (`CLAUDE_SERVER_TOKEN_PASS_USD_DAILY`), and its token limits count Claude output only.
- Evals on DeepSeek: `EVAL_AI=deepseek ./run.sh …`. The box evals retry like the app (an unreadable answer once,
  and `BoxRouting.shouldEscalate` with its retry note, on Claude) and count escalated turns.
- Everything user-facing the model returns is validated by code; never trust model numbers over data (e.g.
  scrolling minutes).
