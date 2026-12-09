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

## Expansion (Phases 15–22) ✅

| # | Phase | Deliverables |
|---|---|---|
| 15 | Living city ✅ | Kinematic ambient traffic on the road graph (lane offsets, braking, honks, panic, carjacking), sidewalk pedestrians that witness and flee, traffic cover lowers police detection |
| 16 | Audio ✅ | SoundGroups + per-player volume settings, music director (calm/wanted/chase/heist/race), per-weapon gunshots, drills, alarms, tyre screech, rotors |
| 17 | Onboarding ✅ | Schema v3, criminal + police tutorial tracks with Coach card and GPS waypoints, rewards, skip/restart |
| 18 | Heist depth ✅ | Crew roles (Hacker/Driver/Muscle/Lookout), heist of the hour, ATMs, courier vans, VIP motorcade escorts |
| 19 | Pursuit ✅ | Police rank unlocks: radio roadblocks, K9, PIT maneuvers, heli spotlight; getaways: hide spots, car wash, car swaps |
| 20 | Progression ✅ | Businesses (income + launder cap), garage slots, rare cars, daily/weekly challenges, achievements + titles, photo mode, car-meet votes |
| 21 | Social & events ✅ | Crew wars, Bank Lockdown + Street Race Night live events, private server owner settings |
| 22 | Hardening ✅ | Vehicle overspeed + rate-limited anti-cheat flags, money anomaly logging, AnalyticsService events for new systems, Lune unit tests in CI, touch-aware UI scaling, set-dressing art pass |

## Expansion II (Phases 23–30) ✅

| # | Phase | Deliverables |
|---|---|---|
| 23 | Heist prep ✅ | Optional prep missions on planning boards (scout, keycard, uniforms, thermite, getaway car) that buff the finale |
| 24 | Police career ✅ | Career titles + insignia, call for backup, unmarked cars, SWAT armor, detective evidence collection |
| 25 | World reactions ✅ | District crime heat (half-life), breaking-news ticker + News app, hot-zone patrol pay, turf protection money, crackdowns |
| 26 | Customization ✅ | Body kits, rims, underglow, liveries, horn picker (some gated by Driver rank) |
| 27 | Heists & activities ✅ | Art gallery, superyacht, freight train + Armored Train event; drift zones, drag strip, off-road trails, demolition derby; boat/heli smuggling |
| 28 | Housing ✅ | Apartments with on-demand interiors, furniture placement, open-door/crew visits; rotating car showroom |
| 29 | Social & seasons ✅ | Coastline Pass (free + cosmetic premium), crew levels + vault + HQ, player bounties, rivalries, mentoring |
| 30 | Polish ✅ | Admin/moderation panel (F8) with bans, reports and audit log; pooled tracers + vehicle LOD; localization (es/pt/fr); more unit tests |
| 31 | City & graphics ✅ | Generic NYC-style city kit (towers, lofts, brownstones, warehouses), full streetscape (sidewalks, crosswalks, lane paint, lamps, trees, steam vents, metro entrances), filmic lighting retune, volumetric clouds, harbour water |
| 32 | Traffic signals ✅ | Signalized grid junctions with deterministic shared timing, client-rendered lamps, AI traffic that stops on red (panicking drivers run it), red-light cameras for player drivers (siren exempt, very fast runs count as reckless driving) |
| 33 | Fines & license ✅ | Persistent fines with due dates and late fees, license points with decay and suspension, red-light/speed camera tickets, officer traffic stops (commission + rep), warrants for overdue fines, phone Fines app |

## Status (code complete, needs Studio playtests)
Every phase is implemented, and each one passed StyLua, Selene, strict luau-lsp and `rojo build` before its commit.
The world, lighting and UI come from `ServerStorage.StudioBootstrap` (see README). `tools/smoke-bootstrap.luau` checks it headlessly in CI, and `tools/unit-tests.luau` covers configs, the data migration chain and shared logic.

Still to do, and only possible in Studio or live:
- Each phase's **exit criteria**: 40-vehicle stress budgets, playtest session length, real heist runs with player cops. Use [`PLAYTEST.md`](PLAYTEST.md).
- Paste real game pass / product ids into `Config/Products` (including `CoastlinePass`) and add licensed radio tracks to `Config/Racing.Stations`.
- Add moderator user ids (or a group) to `Config/Admin`; have native speakers review `src/locale/Game.csv`.
- Add licensed or owned sound and music asset ids to `Config/Audio` (empty ids are skipped silently).
- Art pass over the greybox. The bootstrap only owns `Workspace.HC_World`, so move finished art outside it, or stop re-running `BuildWorld`.

## Policy notes
- **Pink slips** are behind `Features.PinkSlipWagers` (off). Enable only for vehicles bought with earned in-game cash, never Robux-linked items, and re-check Roblox gambling/wager rules first.
- **Radio/aux** uses licensed or owned audio assets only.
- Original IP only: no names, logos, map layouts or assets from existing games.
