# HEAT: Coastline

Open-world cops-vs-criminals heist sandbox set across **Port Solara**, **Bayview** and the **Outskirts**, linked by the Coastal Highway.
Hybrid workflow: **Rojo + VS Code** for all code/config, **Roblox Studio** for map, lighting and UI layout.

## Setup

```bash
rokit install          # rojo, wally, blink, luau-lsp, selene, stylua, wally-package-types, lune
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

## Build the world in Studio (StudioBootstrap)

`src/studio/StudioBootstrap/` (`init.luau` plus the `CityKit` module) syncs to **`ServerStorage.StudioBootstrap`**. Running it again is safe: it rebuilds only what it owns, which is
`Workspace.HC_World`, the `Lighting.HC_*` effects with the `Lighting.HC_Presets` folder, the five StarterGui screens, and the two Teams. It also fills terrain water.

1. `./scripts/setup.sh`, then `rojo serve`.
2. Open an empty Baseplate place. Delete `Workspace.Baseplate` (optional).
3. Connect the Rojo plugin and wait for the sync.
4. Enable **Game Settings → Security → Enable Studio Access to API Services**. Publish the place first if Studio asks; DataStores need this.
5. Run this in **View → Command Bar**:
   ```lua
   require(game.ServerStorage.StudioBootstrap).Run()            -- everything, Day lighting
   require(game.ServerStorage.StudioBootstrap).Run("NightNeon")  -- or Sunset / Rainstorm / CoastalFog / Dawn
   ```
   The Output window prints a summary like `built 850+ instances … RoadNode=51 RobberyTarget=5 …`.
6. Optional, to rebuild one part at a time:
   ```lua
   local B = require(game.ServerStorage.StudioBootstrap)
   B.BuildWorld()                -- greybox map + all tags/attributes
   B.SetupLighting("Sunset")     -- edit-time preview; runtime blends by clock + weather
   B.BuildUI()                   -- HUD, Overlay, Menu, Minigame, Phone → StarterGui
   B.ApplyPlaceSettings()        -- streaming settings + Teams
   ```
7. Check by hand that `Lighting.Technology` is **Future**. The command bar may not be allowed to set it.
8. Press **Play**, or **Test → Start** with 2–4 players for the cop/criminal loops.

What it generates:

| Area | Contents |
|---|---|
| Port Solara | 5×5 street grid with Arterial/Street road nodes, Solara Federal Bank (hack, lasers, vault, 3 cash pallets), Lumen Jewelers (5 display cases), Sundrop Fuel (robbable), The Gilded Tide Casino (2 hacks, lasers, vault, 4 carts, roof helipad), Solara PD (spawn, armory, 3 jail cells, helipad), Palm Heights safehouse, Solara Freight depot, Coastline Customs, Solara Motors, Boardwalk car meet, Solara Marina pier, towers, houses |
| Coastal Highway | 4-lane highway with divider, toll plaza, the elevated Solara–Bay Bridge over the inlet, 2 highway speed traps, rest stop (fuel, repair, meetup), Highway Tow Yard depot, Coastal Sprint race |
| Wetlands | Dirt road, the Saltmarsh Causeway bridge over the creek, marsh shack (fence, safehouse, criminal spawn) |
| Bayview | 4×3 grid, Old Town hideout, Bayview PD outpost, gas station, Bayview Customs, Docks black market + fence, Bayview Docks depot, moored cargo ship (hack + 3 marked containers), cranes, helipad, harbor marina |
| Everywhere | RegionVolumes for every region/district, 4 speed traps, street lights, 13 parked cars, 8 witnesses, 2 convoy route markers, StreamProbe |
| Street crime & getaways | 4 ATMs (Solara ×3, Bayview), 7 hide spots (dumpsters, hedges, marsh reeds), 2 drive-through car washes |
| Set dressing | Beach palms, tower aviation beacons, benches and planters (`HC_World.Props`, no gameplay) |
| City (`HC_World.City`) | Generic New-York-style blocks from `CityKit`: ~450 seeded buildings (setback deco towers and glass towers downtown; brick lofts with storefronts, fire escapes and rooftop water tanks in midtown and Bayview Old Town; brownstone rows with stoops; warehouses on the Docks), raised sidewalks with curbs, crosswalks, stop lines, double-yellow centre lines, lane dashes, lit street lamps, trees, hydrants, steam vents, metro entrances and bus shelters. It never overlaps a gameplay site. No real names or landmarks. |
| Traffic signals | A pole with a mast-arm head and a pole head per approach at every grid junction (`TrafficSignal`), plus an invisible `SignalJunction` box per junction. Timing is shared (`World/Signals`), so lamps render client-side with no network traffic; AI traffic stops on red, and red-light cameras catch player drivers. |
| Fines & license | Red-light and speed cameras and police traffic stops write recorded fines with license points (`Config/Fines`). 12 points suspends the license, and driving suspended near a patrol costs more. Pay in the phone **Fines** app. Overdue fines add a late fee, and a large overdue total becomes a warrant that nearby patrols report. An arrest settles overdue fines. |

Runtime-only tags are never placed by hand: `Vehicle`, `Deployable`, `CuffPrompt`, `TeamPrompt`.

Headless checks, the same ones CI runs:

```
rojo sourcemap default.project.json -o sourcemap.json
lune run tools/smoke-bootstrap.luau .   # world/UI build + tag contracts + GPS
lune run tools/unit-tests.luau .        # configs, data migrations, shared logic
```

## Feature flags & live config

| Where | What |
|---|---|
| `Config/Game.Features` | `AiPolice` (off), `PinkSlipWagers` (off: policy), `Boats`, `Aircraft`, `Smuggling`, `StreetRacing`, `Cruising` |
| `Config/Products` | Game pass / product ids. `0` means not configured (shows "Coming soon", never prompted). Cosmetics and convenience only. |
| `Config/Events` | Live-event rotation. Set the ReplicatedStorage attribute `ForceLiveEvent` = `"NeonCruise"` (etc.) to test one in Studio. |
| `Config/Racing.Stations` | Radio tracks. Add **licensed or owned** audio asset ids only. |
| `Config/Crews` | Crew cost/size, turf points, season length, crew wars |
| `Config/Heists` | Heists, crew roles, heist of the hour, scheduled road runs (convoy, courier van, VIP motorcade) |
| `Config/Pursuit` | Police rank unlocks (radio roadblock, K9, PIT, heli spotlight), hide spots, car wash |
| `Config/Progression` | Businesses, garage slots, daily/weekly challenges, achievements & titles, car-meet votes |
| `Config/PrivateServer` | Owner settings: traffic/pedestrian density, live events, weather and time locks |
| `Config/Traffic`, `Config/Audio`, `Config/Tutorial` | Ambient traffic/pedestrians, sound ids + music, onboarding steps |
| `Config/Prep` | Heist prep missions and which finales use them |
| `Config/Reactions` | District crime heat weights/decay, patrol pay, protection money, news |
| `Config/Customization` | Body kits, rims, underglow, liveries, horns (prices + rank gates) |
| `Config/Activities` | Drift zones, drag strip, off-road trails, demolition derby |
| `Config/Housing` | Apartments (price, size, slots, entrance), furniture catalog, showroom rotation |
| `Config/Pass`, `Config/Social` | Coastline Pass tiers/rewards; bounties, rivalries, mentoring |
| `Config/Admin` | Moderators (user ids / group rank), ban durations, report reasons, F8 panel |
| `src/locale/Game.csv` | Localization table (es, pt, fr) mapped to `LocalizationService.Game` |

## Controls (F1 in game shows the sheet for your device)

| Action | Keyboard | Gamepad |
|---|---|---|
| Phone | M | Select |
| Drive / ride / exit | E / F | Y / B |
| Handbrake · nitro | Space · Shift | A · X |
| Horn · lights · siren · radio | H · L · Q · R | L1 · D-pad |
| Weapons | 1/2/3 · LMB · R | L1 · R2 · X |
| Police tools | G spikes · B roadblock · T radio roadblock (rank 2) · P accept dispatch | D-pad down |
| Heists | E interact · T trunk stash · K jammer | — |
| 1v1 race | flash L twice at a driver · Y/N | — |
| Cancel job · leave race | J · Backspace | — |
| Boat / heli | WASD · Space climb · Ctrl descend | — |
| Police backup · unmarked car | V · phone → Police | — |
| Furniture placement (phone → Home) | mouse · R rotate · click place · Backspace cancel | right stick · X · A · B |
| Moderation panel (admins) | F8 | — |
| Photo mode (phone → Camera) | WASD/QE move · mouse look · F filter · G depth of field · Backspace exit | right stick · B |

See [`docs/PLAYTEST.md`](docs/PLAYTEST.md) for the full playtest checklist.

## Project layout

| Path | Studio location | Contents |
|---|---|---|
| `src/shared` | `ReplicatedStorage.Shared` | `Core/` framework · `Config/` data · `Types/` contracts |
| `src/server` | `ServerScriptService.Server` | `Boot` · `Services/` · `Components/` · generated `Net` |
| `src/client` | `StarterPlayerScripts.Client` | `Boot` · `Controllers/` · `Components/` · `UI/` · generated `Net` |
| `network/net.blink` | — | every remote event (Blink IDL) |
| `src/locale` | `LocalizationService` | `Game.csv` localization table (auto-translates matching GUI text; `Util/Locale.T` for code) |
| `src/studio` | `ServerStorage.StudioBootstrap` | edit-time world/lighting/UI generator |
| `tools/` | — | Lune smoke test for the bootstrap + unit tests |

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
