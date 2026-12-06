# HEAT: Coastline

Open-world cops-vs-criminals heist sandbox set across **Port Solara**, **Bayview** and the **Outskirts**, linked by the Coastal Highway.
Hybrid workflow: **Rojo + VS Code** for all code/config, **Roblox Studio** for map, lighting and UI layout.

## Setup

```bash
rokit install          # rojo, wally, blink, luau-lsp, selene, stylua, wally-package-types
./scripts/setup.sh     # wally install → blink codegen → sourcemap → package types
rojo serve             # then connect from the Rojo Studio plugin
./scripts/analyze.sh   # strict type-check (CI runs this + stylua + selene)
```

> Tool versions in `rokit.toml` were pinned without network verification. Run `rokit update` once and commit.

## Studio place checklist (one-time)

| Setting | Value |
|---|---|
| `Workspace.StreamingEnabled` | ✅ true (server warns at boot if off) |
| `Workspace.StreamingTargetRadius` | 1024 (raise after highway speed tests) |
| `Workspace.StreamingMinRadius` | 384 (fast vehicles) |
| `Workspace.ModelStreamingBehavior` | Improved |
| `Workspace.SignalBehavior` | Deferred |
| `Lighting.Technology` | Future |
| Game Settings → Security | Studio API access on (for DataStores in Studio) |

## Project layout

| Path | Studio location | Contents |
|---|---|---|
| `src/shared` | `ReplicatedStorage.Shared` | `Core/` framework · `Config/` data · `Types/` contracts |
| `src/server` | `ServerScriptService.Server` | `Boot` · `Services/` · `Components/` · generated `Net` |
| `src/client` | `StarterPlayerScripts.Client` | `Boot` · `Controllers/` · `Components/` · `UI/` · generated `Net` |
| `network/net.blink` | — | every remote event (Blink IDL) |

## Conventions

1. **Two scripts total.** `Boot.server` and `Boot.client`. Everything else is a ModuleScript.
2. **Services / Controllers** are tables with `Name` (= module name), optional `Dependencies`, `Init`, `Start`.
   - `Init` must not yield: create state, connect to *other modules'* signals.
   - `Start` may yield: begin I/O (players, network, loops). Start errors are isolated and logged.
   - Modules reference each other with plain typed `require`. The Loader only controls timing.
3. **Components** bind behaviour to CollectionService tags (`Config/Tags`), only inside Workspace,
   and are torn down on untag/destroy/stream-out. Never assume a world instance exists.
4. **Cleanup** — everything you create or connect goes into a Cleaner (Trove). Per-player state hangs off
   `PlayerSessionService.GetCleaner(player)`.
5. **No scripts in Workspace.** Studio assets carry tags + attributes; code reacts.
6. **Data-driven** — tuning, jobs, races, regions, rules live in `Config/`; placement lives in Studio.
7. **Server-authoritative** — the client requests, the server validates and decides. Never trust client data
   beyond Blink's type validation; check proximity, ownership, rate and state.
8. **Crime events** — any system that commits a crime calls `CrimeService.Report`; only `WantedService`
   turns them into heat.
9. **`--!strict` everywhere** (enforced by `.luaurc` + CI).

See [`docs/ROADMAP.md`](docs/ROADMAP.md) for phases.
