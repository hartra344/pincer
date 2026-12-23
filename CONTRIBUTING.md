# Contributing

Coding agents (and humans) should also read [AGENTS.md](AGENTS.md): what Pincer is, the performance rules, checks and PR conventions.

Pincer is laid out so parallel branches rarely touch the same file. Add new work in a new file and register it in one small list.

## Checks (`Sources/PincerChecks`)

- Put a new check in a per-domain file, `Sources/PincerChecks/<Domain>Checks.swift`.
- Add one section entry for it in `Sources/PincerChecks/Registry.swift`, under the suite that should run it: `unit`, `demoCore`, `demoExtras`, `liveCore`, `liveExtras`, `liveNoUsage`, `liveNoReplyTo`, and so on (run by `--demo-core`, `--live-core`, …).
- Don't edit `main.swift`; it only dispatches modes.

## Mock gateway (`mock-gateway/`)

- A handler lives in a domain module, `mock-gateway/<domain>.mjs`. It exports its handler and, if it seeds data, a seed function (`seed<Domain>` / `seed(state)`).
- Register the handler in the `REQUEST_HANDLERS` list in `server.mjs`. Seeded data is set up through `seed.mjs` (`createSeedState` calls each domain's seed function).
- Selftests go in `mock-gateway/selftest/<domain>.mjs`, exporting `run(ctx)`.
- Payloads follow upstream OpenClaw ([openclaw/openclaw](https://github.com/openclaw/openclaw)). Never invent methods or fields.

## Demo gateway (`Sources/PincerKit`)

- Put demo handling in `Sources/PincerKit/DemoGateway+<Domain>.swift` with a `handle<Domain>` handler, and register it in the handler chain in `DemoGateway.handle`.
- Showcase data goes in `DemoGateway+Showcase.swift`.

## Documentation

- Feature behaviour is documented in `website/src/content/docs`: add or edit a guide page and give a new page a sidebar entry in `website/astro.config.mjs`.
- `README.md` only gets a line when a whole new feature area appears. No feature bullets there.

## macOS window toolbar

Switching chats must not remove or re-add a window toolbar item. When one is rebuilt, macOS redraws every toolbar button and the sidebar's Organize and New Chat buttons flash (#84, #262).

- A per-chat `.id` never goes on a full-size detail view or on the root view of a `ToolbarItem`. Put it inside a stable container (a `ZStack` with a fixed or full-size frame), as `ChatHeaderAvatar` does.
- The main window's `ChatView` has no per-chat `.id` at all (#571): it and its transcript table are kept across switches and only the chat swaps. Per-chat UI state goes in `ChatViewState` (held by `ChatScoped`), not in a view's `@State`, so it still starts over for each chat. A change handler that must ignore a switch compares `PerChat` values.
- The chat's title, subtitle and toolbar items live in `ChatChrome`, outside the chat view.
- On macOS the agent's pet and the names are drawn by `ChatNameplate`, over the chat rather than in the toolbar. `NameplateToolbarItems` keeps their room free and measures it, so those items and the removed title stay the same in every chat, including an empty one.
- CI runs `PincerMacDev --toolbar-stability-check`, which fails if a chat switch rebuilds a toolbar item. Run it locally with `PINCER_DEV_NAMESPACE=toolbar-check PINCER_KEYCHAIN=memory swift run PincerMacDev --toolbar-stability-check` (it opens a window for a few seconds).
- `PincerMacDev --chat-switch-probe [ws://url [token]]` times chat switches from a sidebar click to the new chat's rows on screen, in the demo (default) or against a Gateway, and fails when a chat's median switch exceeds 150 ms (#563; `PINCER_SWITCH_BUDGET_MS` changes it). `PINCER_SWITCH_CHATS=N` cycles through N chats. `PINCER_SWITCH_OVERALL_MS` and `PINCER_SWITCH_STALL_MS` also cap the median of all timed switches and the longest stall. The release target is an overall median of 50 ms (#571); CI reports a debug build's timings and fails only past 500 ms; the hosted reuse test and the selection-defaults test are the structural guards. Run it on a release build (`swift build -c release --product PincerMacDev`) with `PINCER_DEV_NAMESPACE=switch-probe PINCER_KEYCHAIN=memory`; it opens a window for about half a minute.
- `PincerMacDev --mini-chat-probe` turns the menu bar item on in the demo and checks the dot, the right-click menu, opening the mini chat (median under 150 ms; `PINCER_MINI_CHAT_BUDGET_MS` changes it), switching chats, sending, and closing. `PINCER_MINI_CHAT_SNAPSHOTS=<folder>` saves the icon on a light and a dark menu bar. Run it with `PINCER_DEV_NAMESPACE=minichat-probe PINCER_KEYCHAIN=memory`.
- CI's **Launch CPU** step runs `scripts/check-launch-cpu.sh` against the debug `PincerMacDev` with the menu bar off, on, and on with the demo, and fails above 50% average idle CPU (#135). See [Building](website/src/content/docs/development/building.md#launch-cpu-check).

## Running checks

`scripts/run-checks.sh` runs the unit tests and every `PincerChecks` mode side by side, each live mode against its own fresh mock. To run one by hand, each mode runs only its own suite:

```sh
swift run PincerChecks                                   # unit (offline) suite
swift run PincerChecks --demo                            # --demo-core + --demo-extras
swift run PincerChecks --demo-core                       # or --demo-extras
cd mock-gateway && PORT=18930 node server.mjs            # a FRESH mock, in another terminal
swift run PincerChecks --live-core ws://127.0.0.1:18930 dev-token   # or --live-extras
swift run PincerChecks --live-no-usage ws://127.0.0.1:18931 dev-token       # mock: MOCK_NO_USAGE=1
swift run PincerChecks --live-no-reply-to ws://127.0.0.1:18932 dev-token    # mock: MOCK_NO_REPLY_TO=1
cd mock-gateway && npm ci && npm run selftest            # the mock's own selftest
swift test                                               # PincerKit unit tests
```

Live modes need a fresh mock each, because they change its state. Modes and environment variables are described in [Building](website/src/content/docs/development/building.md#self-checks).

CI shards this script with `CHECKS_SHARD=unit` and `CHECKS_SHARD=checks`; locally the default (`all`) is unchanged.

## Lint gates

`scripts/lint.sh` runs the dead-code and duplication gates CI runs: Periphery for Swift, jscpd for copy-paste, and knip for `mock-gateway/` and `push-relay/`. Each fails only on findings beyond its baseline in `scripts/lint/`. Delete what's unused rather than baselining it; something used only from `Apps/` or iOS-only code gets a `// periphery:ignore - <reason>` comment. After removing duplication or dead code, run `scripts/lint.sh --update-baselines` so it stays gone. See [Linting](website/src/content/docs/development/linting.md).
