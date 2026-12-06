# Roadmap (v2: multi-city & driving)

**Vertical slice** = Phases 0–9: Port Solara Downtown edge (Jewelry Store heist + Gas Station robbery),
the Coastal Highway corridor, and a Bayview hub outpost. Player cops only (AI police deferred).

| # | Phase | Deliverables | Exit criteria | Est. |
|---|---|---|---|---|
| 0 | Foundations ✅ | Rokit/Rojo/Wally/Blink, CI, Loader, Component binder, Signal/Logger/Cleanup, session handshake, CrimeService bus, Tags, Types + Config for Regions/Highway/Jobs/Racing/Cruising | Boots clean, strict type-check passes, StreamProbe binds/unbinds on stream | 1 wk |
| 1 | Core runtime + world shell ✅ | DataService (ProfileStore, schema v1: Cash/DirtyCash, Criminal/Police/**Driver** rep), EconomyService ledger, teams, sprint/stamina/vault/climb, UI theme/motion + HUD shell, WorldClock/Lighting/Weather v1, **RegionService** (RegionVolumes → current region/district, ambience), **RoadGraph** from tagged nodes + A* GPS route, greybox Downtown edge + highway + Bayview outpost | Persisted data; region transitions with lighting/audio blend; GPS route Solara→Bayview drawn on minimap | 3–4 wks |
| 2 | Vehicles & highway ✅ | Raycast chassis + handling profiles, wet traction, **multi-seat passenger sync**, fuel/repair/damage/nitro/trunk, lockpick/hotwire, garage + summon, respray shop, **synced radio** (server-time playback), **SpeedTrap/TollGate** components → CrimeService, server movement validation | 40-vehicle stress test holds budgets; speed traps fire correct crime events; passengers hear same radio | 4–5 wks |
| 3 | Combat & arrest ✅ | Weapons, limited loadout, server-validated hitscan + rewind, downed/cuff/taser, spike strips, roadblocks, bounty + anti-farm | Cop vs. criminal loop end-to-end | 2–3 wks |
| 4 | Wanted & witness ✅ | WantedService consumes CrimeService: stars 1–6, witnesses/cameras/speed traps, vehicle + outfit profile, search radius + cooldown, respray/outfit breaks profile | Commit → profiled → change car/outfit unseen → lose heat | 2–3 wks |
| 5 | Robberies & heists ✅ | Heist framework + state machine, LaserGrid/HackPanel/Keycard/DisplayCase/Camera, duffel, Gas Station + Jewelry Store, Fence | 3-crew heist → escape → fence with live player cops | 3–4 wks |
| 6 | **Jobs & logistics** ✅ | JobService + JobDepot components: freight (Timed/Fragile), passenger/VIP (driving-style rating), tow, **smuggling** (scan/spot heat via CrimeService, police alert) | Full Solara↔Bayview run for each job kind; payouts ledgered | 2–3 wks |
| 7 | **Cruising & racing** ✅ | MeetupZones, convoy detection + capped bonuses, Sprint/Circuit races, **headlight/horn 1v1 challenge** on road-graph routes, server checkpoint validation (min segment time), ghost start, leaderboards (OrderedDataStore) | Race with 4 players, cheated checkpoint rejected, times on board | 3 wks |
| 8 | Smartphone ✅ | Phone shell + AppRegistry: Map/GPS, Heists, **Jobs**, **Races**, Garage, Bank, Crew, **Radio** | Every slice action reachable via phone on KB/gamepad/touch | 2 wks |
| 9 | Slice polish & test ✅ | PBR/neon art pass, audio/reverb zones, VFX/camera juice, perf vs budgets, input pass, analytics, closed playtest | Budgets met; avg session ≥ 25 min | 2–3 wks |

**Slice estimate: ~24–31 weeks solo.**

## Post-slice ✅
10 AI police pool (patrol/SWAT, behind `Features.AiPolice`) ✅ · 11 Bank + Armored Truck + black market ✅ · 12 full map (Beachfront, Suburbs, Bayview Docks, Wetlands) + boats/helicopters + Cargo Ship ✅ · 13 Crews/Syndicates, turf, Infamy prestige, seasonal boards ✅ · 14 Monetization (cosmetic wraps, bundles, duffel/VIP convenience, private servers) + Casino + live events ✅.

## Status (code complete, needs Studio playtests)
Every phase is implemented, and each one passed StyLua, Selene, strict luau-lsp and `rojo build` before its commit.
The world, lighting and UI come from `ServerStorage.StudioBootstrap` (see README). `tools/smoke-bootstrap.luau` checks it headlessly in CI.

Still to do, and only possible in Studio or live:
- Each phase's **exit criteria**: 40-vehicle stress budgets, playtest session length, real heist runs with player cops. Use [`PLAYTEST.md`](PLAYTEST.md).
- Paste real game pass / product ids into `Config/Products` and add licensed radio tracks to `Config/Racing.Stations`.
- Art pass over the greybox. The bootstrap only owns `Workspace.HC_World`, so move finished art outside it, or stop re-running `BuildWorld`.

## Policy notes
- **Pink slips** are behind `Features.PinkSlipWagers` (off). Enable only for vehicles bought with earned in-game cash, never Robux-linked items, and re-check Roblox gambling/wager rules first.
- **Radio/aux** uses licensed or owned audio assets only.
- Original IP only: no names, logos, map layouts or assets from existing games.
