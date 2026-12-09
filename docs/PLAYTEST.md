# Playtest checklist

## Setup

- Build the place with StudioBootstrap. Steps are in the [README](../README.md#build-the-world-in-studio-studiobootstrap).
- Turn Studio API access on.
- Use **Test → Start** with 3–4 players: 1 Police, 2–3 Criminals. Use 2 players minimum for the cop loops.
- Press **F3** for the perf overlay and **F1** for controls.
- Values in brackets are the current config. Studs/s → mph ≈ ×0.63.

Tip: in the server command bar, `game.ReplicatedStorage:SetAttribute("ForceLiveEvent", "DoubleHeat")` forces a live event. Set it to `""` to stop.

---

## 0. Boot, data & streaming

- [ ] The server Output shows `HEAT: Coastline 0.14.0 server ready`.
- [ ] Output shows no `StreamingEnabled is OFF` warning.
- [ ] No errors in either Output.
- [ ] The team select screen appears. Picking Criminal spawns you at a safehouse; picking Police spawns you at a PD.
- [ ] Police are capped at 40% of the server.
- [ ] Leave and rejoin. Cash, rep, vehicles, wraps, duffel tier and crew all persist.
- [ ] Walk 1,200+ studs from Downtown. The `StreamProbe` and heist interiors stream out and back in, and nothing errors.
- [ ] The HUD region/district label changes in each area: Downtown, Beachfront, Palm Heights, Coastal Highway, Wetlands, Old Town, Bayview Docks.
- [ ] Lighting and ambience blend on each change.

## 1. Movement, HUD & phone

- [ ] Sprint (Shift) drains the stamina bar.
- [ ] Space vaults a low wall.
- [ ] Climbing a ledge works.
- [ ] The HUD shows the minimap, wanted stars, cash (clean/dirty), health/armor/stamina, the weapon panel, and the speedometer while driving.
- [ ] **M** opens the phone.
- [ ] Every app opens and Back works: Map, Jobs, Heists, Garage, Bank, Crew, Radio, Races, Store, Settings.
- [ ] Map → tap a place. A GPS route is drawn on the minimap.
- [ ] A Solara → Bayview route uses the highway and bridge.
- [ ] Gamepad (Select) and touch (Phone button) can reach every app.

## 2. Vehicles & highway

- [ ] Phone → Garage → summon the Compact. It spawns on the nearest road and you get a GPS waypoint.
- [ ] Summon again within 8 s. You see "Summon is on cooldown" (VIP: 4 s).
- [ ] Drive at highway speed. Handling and the handbrake (Space) work.
- [ ] Nitro (Shift) shows a flame and drains.
- [ ] Rain reduces traction.
- [ ] A second player rides (F). Both hear the same radio station (R cycles), and the seat/exit sync is correct.
- [ ] **Speed trap** on the highway (limit 120 + tolerance 20 studs/s):
  - Below about 140 studs/s nothing happens.
  - Above 140, the camera flashes and you are fined [$250].
  - Above 190 you also get heat, and the vehicle profile is captured.
- [ ] **Toll** before the Solara–Bay Bridge:
  - A slow crossing (< 45 studs/s) is charged [$50].
  - Blasting through causes TollEvasion heat.
  - Police are exempt.
- [ ] Fuel: drive until the gauge drops, then refuel at a pump (FuelPump pad).
- [ ] Repair: crash for damage, then use a RepairBay.
- [ ] A wrecked vehicle can be recovered (fee) via the Garage.
- [ ] Parked car: lockpick or hotwire one. That is VehicleTheft, and it only causes heat when witnessed.
- [ ] Carjack an occupied car. That is Carjacking.
- [ ] Mod Shop (Coastline Customs):
  - Engine, brakes, handling, nitro and armor upgrades apply.
  - A respray changes the paint.
  - A plate change goes through the filter.
  - An owned wrap applies for free.
- [ ] The Dealer sells cars. Boats and helicopters show only while their flags are on.

## 3. Combat & arrest

- [ ] Weapons on 1/2/3. Hits register under latency, using server rewind.
- [ ] Shots through walls are rejected.
- [ ] Taser: the criminal is tased, then cuffable.
- [ ] Downed state: a cuff prompt appears for police only.
- [ ] Arrest sends the criminal to a JailCell for 12 s/star (minimum 15 s) and pays the officer a bounty [$750/star] plus rep.
- [ ] Spike strip (G) pops tires. The car slows until repaired.
- [ ] Roadblock (B) works.
- [ ] Both deployables expire.
- [ ] Spawn protection: shooting a freshly spawned player does no damage.
- [ ] Anti-farm: repeated arrest/kill between the same two players pays less.
- [ ] Black Market (Docks): buy a weapon, a tool or a duffel tier. Police are refused.
- [ ] Armory (PD): police loadout.

## 4. Wanted heat & witnesses

- [ ] A crime with **no witness** (empty Wetlands, no cameras) adds no heat.
- [ ] The same crime near a Witness NPC, a camera or another player adds heat.
- [ ] Star thresholds are 20/60/130/230/360/520.
- [ ] Robbery = 70 heat, which is 2★.
- [ ] Heist alarm = 130, which is 3★.
- [ ] Stars show on the HUD.
- [ ] Police get a dispatch from 2★. **P** accepts it and gives a waypoint to LastKnown.
- [ ] Spotted vs Searching:
  - Breaking line of sight shows the search radius.
  - After 25 s unseen, heat decays.
  - Decay is faster outside the radius (×2.5).
- [ ] Profile break:
  - Unseen respray, plate swap or outfit change (Wardrobe) cuts heat by 40%.
  - The police vehicle profile no longer matches.
  - A respray while police are watching does not break the profile.
- [ ] Police within 60 studs identify you regardless of profile.
- [ ] Police in cars read plates at 140 studs.
- [ ] Night lowers detection range (×0.7). Fog and storm lower it further.
- [ ] Evading police at speed adds EvadingPolice heat every 20 s.
- [ ] Death halves heat.

## 5. Robberies & heists

For each site:

- Check that the phone Heists app shows Open → Active → Cooldown.
- Check that the stage objective and timer show on the HUD.
- Check that loot goes to the duffel (capped by tier) and escaping past EscapeRadius gives rep.

Sites:

- [ ] **Sundrop Fuel** (Gas Station):
  - Grab 2 registers [$600 each].
  - Escape 220 studs.
  - About 1★.
- [ ] **Lumen Jewelers**:
  - Smash 4 display cases [$1,500].
  - Cameras and the clerk witness you.
  - Escape 350 studs.
- [ ] **Solara Federal Bank**:
  1. Hack the panel (minigame). Lasers drop.
  2. Drill the vault for 45 s. Police can **Jam drill**.
  3. Bag 3 pallets [$6,000].
  4. Escape the cordon.
  - Tripping a laser before the hack raises the alarm.
  - A cloned keycard skips the hack.
  - The camera jammer (K) blinds cameras for 60 s.
- [ ] **Bayview Cargo Ship**:
  1. Timing-lock minigame.
  2. Unload 3 marked containers [$8,000].
  3. Get off the docks.
- [ ] **The Gilded Tide Casino** (5 stages):
  1. Security office hack. Only the office console is active.
  2. Cage timing lock. Only the cage lock is active.
  3. Drill the counting-room vault for 60 s.
  4. Bag 4 carts [$7,000].
  5. Escape the strip.
- [ ] **Armored Convoy** (every 15 min):
  - Police get a dispatch and the truck's live position.
  - Shoot it to 50%. It stops.
  - Drill the doors, then grab 4 crates [$4,000].
- [ ] MinPolice gating stops a heist from starting below its minimum police count.
- [ ] Trunk stash (T) keeps the loot in the car.
- [ ] Downed/arrested players lose their duffel.
- [ ] **Fence** (Docks or Saltmarsh): sell loot for dirty cash.
  - Crewmates nearby give +5% each (max 3).
  - Owning that district's turf gives another +5%.
- [ ] Launder dirty cash via the Bank app [65%, daily cap]. This is blocked while wanted.

## 6. Jobs & logistics

- [ ] JobDepot (Solara Freight) → job board lists the jobs for the PortSolara origin.
- [ ] **Freight Solara → Bayview**:
  - A truck spawns and the GPS route goes to the Bayview Docks depot.
  - The timer is shown.
  - Payout is ledgered.
- [ ] **Fragile Electronics** (Bayview → Solara): crashes reduce the payout.
- [ ] **VIP Airport Run**:
  - The passenger rates your driving style.
  - Harsh braking or crashes lower the tip.
- [ ] **Highway Recovery** (Tow Yard): hook the broken-down car and tow it to Solara.
- [ ] **Docks Contraband** (smuggling):
  - Police near the van get a "search" prompt.
  - Scanners add heat.
  - A search seizes the cargo and pays a bounty plus rep to the officer.
- [ ] Driving in a convoy with others on a job gives a convoy bonus (+10%/player, max 3).
- [ ] **J** cancels a job.
- [ ] Job cooldowns persist.
- [ ] Rush Hour event: jobs pay +50%.

## 7. Cruising & racing

- [ ] **Convoy**: 3+ vehicles within 80 studs at 30+ studs/s.
  - InConvoy shows on the HUD.
  - +4 Driver rep and +$40 per minute, capped at 20 min/session.
- [ ] **Meetup**: park in the Boardwalk lot or the Rest Stop. InMeetup gives +2 rep/min.
- [ ] **Coastal Sprint** (start pad at the Solara highway edge):
  - Lobby, then entry fee [$500].
  - Ghost start for 6 s, with no collisions.
  - 6 checkpoints over the bridge to Bayview.
  - Prizes [$2,500/1,200/600], and the winner also gets the pot.
- [ ] **Downtown Neon Circuit**: 3 laps of 4 checkpoints around the bank block.
- [ ] Skipping a checkpoint or teleporting is rejected (minimum segment time ×1.15).
- [ ] **Backspace** leaves a race and refunds the fee before the start.
- [ ] Leaderboard: phone → Races → race → global top 10. Your personal best updates.
- [ ] **1v1**: flash headlights (L) twice at another driver.
  - The target answers Y/N.
  - The route is generated on the road graph.
  - The cash wager is escrowed and paid to the winner.
  - Pink slips stay off.
- [ ] Neon Cruise Night event: convoy rep/cash ×2, race prizes ×1.5, Neon Pulse wrap on finish.

## 8. Boats, helicopters & parachutes

- [ ] Buy a SpeedBoat and summon it. It appears at the nearest Marina (Solara pier or Bayview harbor) and floats at sea level.
- [ ] Skylark helicopter: summon it to a helipad (PD roof, Casino roof, Docks).
- [ ] Space climbs, Ctrl descends, and the rotor spins.
- [ ] Jump from the heli or a tall tower, then press Space. The parachute deploys.
- [ ] Police boat and heli exist for police only.

## 9. Crews, turf & seasons

- [ ] Phone → Crew → found a crew with `Name|TAG`.
  - Costs $25,000 and needs rank 3.
  - Filtered or taken names are rejected.
- [ ] Invite another player by name. They get a toast and accept in the Crew app.
- [ ] The nametag shows `[TAG]`.
- [ ] Promote or demote an officer.
- [ ] Kick a member.
- [ ] The leader leaves and leadership passes to the most senior member.
- [ ] Disband frees the name.
- [ ] Turf: escape a heist, win a race or deliver a job as a crew.
  - That district's points rise, and the owner shows in Crew → Turf map.
  - The ReplicatedStorage attribute `Turf_<District>` is set.
- [ ] Season boards (players and crews) load in the Crew app and show the time remaining.
- [ ] Infamy:
  - At max criminal rank, "Gain Infamy" resets criminal rep.
  - Infamy +1, a badge, and the "Infamous" wrap.
  - Below max rank you get a warning.

## 10. Store, wraps & live events

- [ ] Store app: with ids = 0, passes and products show "Coming soon" and are disabled.
- [ ] With test ids configured on a published place, the purchase prompt appears and the item is delivered once.
- [ ] Replaying the receipt does not grant it twice: PlayerData.Receipts holds the purchase.
- [ ] VIP: faster summons, free resprays, VIP badge.
- [ ] Duffel+: duffel tier ≥ 2.
- [ ] Owned wraps are listed in Store → My wraps and applied for free at a Mod Shop.
- [ ] Wraps persist on summon.
- [ ] Live events rotate every 2 h, active for 40 min.
- [ ] The banner shows in the Store app, and a toast appears on start and end.
- [ ] Coastal Storm forces Storm weather.
- [ ] Double Heat gives ×2 heist rep.

## 11. AI police (flag)

- [ ] With `Features.AiPolice = false`, no AI units spawn.
- [ ] Set it to true in Studio only. AI patrols spawn up to the pool cap and respond to 2★+.
- [ ] AI patrols despawn cleanly, with no leaks in F3 instance counts after 10 min.

## 12. Performance & stability

- [ ] 40 vehicles stress test: server heartbeat ≥ 55 Hz and client FPS on target.
- [ ] Memory is flat over 15 min (F3).
- [ ] With 4 players for 20 min (heist, chase, race, job): no errors in server or client Output.
- [ ] Remote rate limiting: spamming phone actions shows no errors and no duplicate rewards.
- [ ] Leave mid-heist, mid-race and mid-job. The others continue, nothing leaks, and the data saves.

## 13. Traffic, pedestrians & audio (Phases 15–16)

- [ ] Ambient cars drive the road graph in lane, brake for each other and honk when blocked.
- [ ] Gunfire near traffic makes it panic; carjacking a traffic car reports Carjacking.
- [ ] Pedestrians walk sidewalks, flee from gunfire and act as witnesses.
- [ ] Settings → volumes change music/effects/vehicle/interface groups and persist after rejoin.
- [ ] Music shifts calm → wanted → chase → heist → race as the situation changes.

## 14. Tutorial (Phase 17)

- [ ] New player: Coach card appears for the chosen team; each step advances with its action and sets a waypoint.
- [ ] Skip works; Settings → Restart tutorial replays it; reward paid once.
- [ ] Existing (v2) profile migrates with the tutorial marked done and enough garage slots.

## 15. Heist roles & dynamic crimes (Phase 18)

- [ ] Phone → Heists → Role: pick Hacker/Driver/Muscle/Lookout; can't change mid-heist.
- [ ] Hacker gets an easier minigame and faster drill; Driver crews escape sooner; Muscle takes less damage mid-heist.
- [ ] Lookout: police near the heist appear as blue minimap blips every few seconds.
- [ ] Loot grows +5% per different role in the crew. The HOT heist pays extra loot and rep.
- [ ] ATMs: timing hack then cassette grab; escape radius is short.
- [ ] Courier van and VIP motorcade spawn on schedule; police near the motorcade earn pay; stopping it pays criminals a ransom.

## 16. Pursuit & getaways (Phase 19)

- [ ] Police rank 2+: T drops two barriers + spikes on the road ahead of the nearest suspect (60 s cooldown).
- [ ] Rank 3+ on foot: K9 flags a criminal carrying a duffel nearby.
- [ ] Rank 4+: tapping a fleeing car's rear quarter at speed spins it out.
- [ ] Rank 5+ police heli: spotlight on; suspects below stay spotted.
- [ ] Hide in a dumpster while unseen; police within 10 studs or a Search reveal you.
- [ ] Car wash breaks the vehicle profile ($250) when unseen; swapping into an unprofiled car also does.

## 17. Progression (Phase 20)

- [ ] Buy a business, wait, collect clean cash; upgrades raise income and the daily launder cap.
- [ ] Buy garage slots; a full garage blocks dealer purchases.
- [ ] Daily (3) + weekly (3) challenges show in Profile and the CHALLENGES tracker; completing one pays out once.
- [ ] Achievements unlock titles; equipping one shows on the nametag after respawn too.
- [ ] Photo mode hides all UI; filters and depth of field work; exiting restores the HUD and camera.
- [ ] Car meet: vote for a ride; after the round the winner is announced and paid.

## 18. Crew wars, events & private servers (Phase 21)

- [ ] Leader declares war on a rival crew (2+ online each); fighting them adds no wanted level; kills score and add turf.
- [ ] War ends after 15 min with payout to the winners; the same pair can't re-declare for an hour.
- [ ] `ForceLiveEvent = "BankLockdown"`: bank loot ×2, police bounties ×1.5.
- [ ] `ForceLiveEvent = "StreetRaceNight"`: clock jumps to 22:00, clear weather, race prizes ×2.
- [ ] Private server owner: Settings shows Server rows; traffic/pedestrians/events/weather/time changes apply and persist.

## 19. Hardening (Phase 22)

- [ ] A speed-hacked vehicle logs an AntiCheat warning (rate-limited) without kicking.
- [ ] Granting >$150k at once or >$400k in 10 min logs a money anomaly.
- [ ] On a phone-sized viewport the Phone and menus fit on screen.
- [ ] `lune run tools/unit-tests.luau .` passes locally and in CI.

## 20. Heist prep & police career (Phases 23–24)

- [ ] Phone → Plans: start the Bank's Scout prep, finish it, and the next Bank heist gets +90 s.
- [ ] Keycard prep grants a Keycard tool; Getaway Car prep delivered in a sports car shrinks the escape radius.
- [ ] A rank 3 officer can call backup (V); others get a dispatch. Rank 4 officers can spawn an unmarked car (2 min cooldown).
- [ ] After a reported crime, an evidence marker appears; police collect it (cash, rep, case reopened) and criminals can wipe it.

## 21. World reactions & customization (Phases 25–26)

- [ ] Repeated crimes in Downtown raise its heat (phone → News → District heat), then a "Crime wave" headline appears.
- [ ] Police in a district with 15+ heat get patrol pay every minute; a crew that owns turf gets protection money every 10 min unless the district is in a crackdown (70+).
- [ ] Mod shop: install the Track kit, Neon rims, pink underglow, Side Slash livery and the air horn; they persist after re-summoning the car.

## 22. New heists & activities (Phase 27)

- [ ] Art gallery, yacht and freight train heists run start to finish; `ForceLiveEvent = "ArmoredTrain"` multiplies train loot ×2.5.
- [ ] Drift on the Ridge Drift Pad: a combo banks cash when you straighten out; a new best makes the news.
- [ ] Coast Quarter-Mile: stopping in the start box triggers a countdown; moving early is a false start.
- [ ] Saltmarsh Loop / Ridgeback Run: checkpoints show on GPS; finishing in time pays out.
- [ ] Derby Bowl: two drivers enter, the lobby counts down, the last car running wins the pot.
- [ ] Harbor Run (boat) and Sky Drop (helicopter) smuggling jobs start at the marina/helipad drop boards.

## 23. Housing (Phase 28)

- [ ] Buy the Canal Street Studio at its entrance, go inside, place furniture (rotate with R), leave and come back: the layout persists.
- [ ] Open your door (phone → Home); a friend sees "Visit" at the entrance. Crew can always visit. The owner leaving sends visitors home.
- [ ] Wanted players can't go inside. Respawning puts you back on the street.
- [ ] Solara Motors pedestals show spinning cars that rotate every 10 min; their prompt opens the dealer focused on that car.

## 24. Pass, crews & social (Phase 29)

- [ ] Earning rep raises Coastline Pass XP; tiers can be claimed on the phone; premium rows say they need the pass.
- [ ] Crew XP grows from members' rep; at crew level 2 the Bayview Crew HQ vault accepts deposits; only officers can withdraw.
- [ ] Put a bounty on a player; another player's takedown or arrest collects it; it refunds after 15 min if unclaimed.
- [ ] Two players trading two takedowns each become rivals (headline); a revenge takedown pays a bonus.
- [ ] A rank 6 veteran offers to mentor a rookie, the rookie accepts, the mentor earns cash as the rookie gains rep.

## 25. Moderation, performance & localization (Phase 30)

- [ ] In Studio, F8 opens the moderation panel: goto/bring/freeze/clear wanted, announce, force an event, test cash grant.
- [ ] Report a player from phone → Social; admins get a notification and the report shows in the panel.
- [ ] A temporary ban kicks the player, and rejoining before it ends is refused (needs DataStore access).
- [ ] Vehicles far from the camera lose their lights and kit details, and those come back as you approach.
- [ ] Set the Roblox language to Español: phone app names and team-select text are translated.

## 26. City & graphics (Phase 31)

- [ ] `Run()` prints a `city … buildings` summary. Downtown has deco/glass towers, Midtown lofts with storefronts, the east side brownstones, the Bayview Docks warehouses.
- [ ] No building, sidewalk or lamp blocks a gameplay site entrance (bank, casino, stations, garages, gas stations, depots).
- [ ] Cars mount the 0.7-stud curb without getting stuck; NPC traffic stays on the road.
- [ ] At night the street lamps light the sidewalks and some windows are lit; steam rises from street vents.
- [ ] Day looks neutral and filmic (no candy saturation), with clouds; harbour water is dark and reflective.
- [ ] Frame rate stays acceptable on a low-end phone in Downtown with streaming on.

## 27. Traffic signals (Phase 32)

- [ ] Every grid junction has working lights: X and Z roads never show green together, with yellow and an all-red gap between them.
- [ ] Two clients see the same light state at the same junction.
- [ ] AI cars queue behind the stop line on red and pull away on green; cars fired upon run the light.
- [ ] Driving a player car through a red (above ~10 mph) shows a red-light camera warning; a police car with its siren on is not flagged.
- [ ] Running a red at very high speed also adds heat (RecklessDriving).

## 28. Fines & license (Phase 33)

- [ ] Running a red or tripping a speed camera adds a fine plus points in phone → Fines; cash is not taken until you pay.
- [ ] Pay one fine and Pay all both take cash and clear the list; with too little cash you get a warning.
- [ ] Reaching 12 points suspends the license, and driving near a police officer while suspended adds a "Driving while suspended" fine (2-minute cooldown).
- [ ] A fine left unpaid for 20 minutes shows OVERDUE (+25%). An overdue total of $800 or more shows WARRANT, and a nearby patrol adds heat.
- [ ] Police: phone → Fines → Write a ticket lists nearby players. Ticketing a stopped driver who isn't wanted pays the officer 30% plus rep; a moving, wanted or recently ticketed driver is refused.
- [ ] Being arrested settles overdue fines. Fines, points and suspensions survive a rejoin.
