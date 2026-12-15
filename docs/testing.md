# Testing: core, server, evals and the app test runner

How to check a change. Commands are in AGENTS.md; this is the dev-build test runner and its command language.

### 0.1 Seeing the app: the test runner

Write a command script and run `scripts/test/sim.sh script.txt` (CI simulator, ~10 min) or
`scripts/test/device.sh [--wifi] script.txt` (the phone over USB, or the same Wi-Fi with `--wifi` after one USB install
from this computer; Productium Dev open), then read `shots/*.png`,
`dumps/*.txt` and `results.txt` under `test-runs/<time>/`. Add a scenario in `Scenarios.swift` (with a
`ScenarioTests` case) when a state can't be reached with commands.

Dev builds (`dev` branch → `dev-build` pre-release, "Productium Dev", bundle id `….productium.dev`, scheme
`productium-dev://`) install next to the real app with their own data. They read test scripts from
`Documents/test/commands.txt` (`App/Model/TestHooks.swift`), one command per line:

| Command | Does |
|---|---|
| `scenario <name>` | replace all data with a seeded state: `fresh`, `today`, `history`, `evening`, `alerts`, `leaderboard` (`Scenarios.swift`) |
| `reset` | empty state (onboarding) |
| `tab <today\|schedule\|board\|tasks\|review\|group\|settings>` | switch tab (closes sheets) |
| `appearance <light\|dark>` | the window's light or dark look (v2.1 §10.2) |
| `textsize <default\|largest>` | the app's Dynamic Type: the phone's own, or the largest (`AppModel.testTextSize`) |
| `scroll <card>` | one of `TestHooks.cards` (Today: `upnext grid gaps tomorrow`; Review: `week where mood note progress time group`); any other id fails the run |
| `review` | the Review tab |
| `now <action>` | a Now Live Activity button: `stop`, `start:<title>`, `answer:<id>:<answer>`, `yes:<ref>`, `no:<ref>`, `task:<id>` |
| `backup` | write the daily backup now (needs a folder picked) |
| `open <url>` | any link, e.g. `productium-dev://gap` (pause sheet), an invite link |
| `say <text>` | the box (requires Claude; offline messages queue) |
| `start <title>` · `start-next` (what the pause sheet / Control Center do) · `stop` · `mood <1-5>` · `confirm-today` | the log |
| `approve` · `decline` · `answer <yes\|no\|skipped\|sick\|no-school>` · `dismiss` | cards and sheets |
| `refresh` · `replan` · `learn` · `leaderboard` | background work, on demand |
| `server` | the API key from `Documents/test/server-key.txt` (`connect-server.sh`) into the Keychain |
| `wait <s>` · `shot <name>` · `dump <name>` | timing, a screenshot (`shots/`), the state as text + JSON (`dumps/`) |

Results go to `results.txt` (`ok` / `ERR` per line, then `DONE`). Taps and typing aren't simulated: every action has
a command. Not reachable from inside the app: the Lock Screen / Live Activity, Control Center, notifications.

- **Setup after updates:** `AppModel.setupVersion` (standard defaults `setup.version`). When an update adds setup steps
  it's bumped, and onboarding runs once in `updating` mode with only the new pages. Test scenarios mark setup done.
- **Simulator (no phone, ~10 min):** `scripts/test/sim.sh [script.txt]` runs `.github/workflows/ui-test.yml` on a
  macOS runner and downloads everything to `test-runs/<time>/`. Default script: `smoke.txt` (every screen, every scenario).
- **iPhone over USB:** install the `dev-build` IPA with Impactor, open Productium Dev, then
  `scripts/test/device.sh [script.txt]` (pymobiledevice3 pushes the script and pulls the results).

## 11c. Dev builds and the test runner

- `dev` builds are a separate app: `<prefix>.productium.dev`, "Productium Dev", `AppIconDev`, scheme `productium-dev`
  (`AppInfo`: links, the Reminders list and calendar are named after the build; dev never writes to Health). CI sets
  APP_ID / APP_NAME / APP_SCHEME / APP_ICON from the branch.
- `TestHooks` (dev only) runs `Documents/test/commands.txt`: scenarios (`Scenarios.swift`, tested in `ScenarioTests`),
  tabs, links, box text, start / stop, approvals, questions, scrolling to cards, screenshots and text dumps.
  `scripts/test/sim.sh` runs a script on a CI simulator (`ui-test.yml`, under lldb so a crash leaves a backtrace) and
  downloads `test-runs/<time>/`; `scripts/test/device.sh` does the same on a USB iPhone (above).
